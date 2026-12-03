package configuration

import (
	"bytes"
	"context"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"

	"encoding/json"
	"errors"
	"github.com/lightarrives/ReadyAgent/apps/readyagent-local-bridge/internal/credential"
	"os"
	"path/filepath"
	"reflect"
	"testing"
)

func TestWorkBuddyAddSwitchRemove(t *testing.T) {
	f := newGlobalFixture(t)
	dir := filepath.Join(f.home, ".workbuddy")
	t.Setenv("WORKBUDDY_CONFIG_DIR", dir)
	if err := os.Mkdir(dir, 0700); err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(dir, "models.json")
	original := []byte(`{"metadata":{"int":9007199254740993},"models":[{"id":"foreign","ccSwitchProviderId":"other","secret":"preserve"}],"availableModels":["builtin","foreign"]}`)
	if err := os.WriteFile(path, original, 0600); err != nil {
		t.Fatal(err)
	}
	req := WorkBuddyRequest{Action: "apply", ProviderID: "relay", Name: "Relay", BaseURL: "http://localhost:8888/v1/", APIKey: "fixture-key", Models: []WorkBuddyModel{{ID: "text-a", Tools: true}, {ID: "text-b"}}}
	status, err := f.manager.WorkBuddyModels(req)
	if err != nil || status.Managed != 2 || status.Other != 1 {
		t.Fatalf("apply: %+v %v", status, err)
	}
	read := func() []byte {
		data, err := os.ReadFile(path)
		if err != nil {
			t.Fatal(err)
		}
		return data
	}
	before := read()
	var applied struct {
		Models          []map[string]any
		AvailableModels []string
	}
	if err := json.Unmarshal(before, &applied); err != nil {
		t.Fatal(err)
	}
	model := applied.Models[1]
	if model["id"] != "text-a" || model["url"] != "http://localhost:8888/v1/chat/completions" || model["apiKey"] != req.APIKey || model["supportsToolCall"] != true || !reflect.DeepEqual(applied.AvailableModels, []string{"builtin", "foreign", "text-a", "text-b"}) {
		t.Fatal("unexpected model or allowlist")
	}
	req.Models = []WorkBuddyModel{{ID: "foreign"}}
	if _, err := f.manager.WorkBuddyModels(req); !errors.Is(err, ErrWorkBuddyDuplicate) || !bytes.Equal(before, read()) {
		t.Fatal("conflict changed the file")
	}
	req.Models = []WorkBuddyModel{{ID: "replacement"}}
	if _, err := f.manager.WorkBuddyModels(req); err != nil {
		t.Fatal(err)
	}
	if bytes.Contains(read(), []byte("text-a")) {
		t.Fatal("old model survived switch")
	}
	if _, err := f.manager.WorkBuddyModels(WorkBuddyRequest{Action: "remove"}); err != nil {
		t.Fatal(err)
	}
	var originalDoc, restoredDoc map[string]json.RawMessage
	compact := func(b []byte) string {
		var out bytes.Buffer
		if err := json.Compact(&out, b); err != nil {
			t.Fatal(err)
		}
		return out.String()
	}
	if json.Unmarshal(original, &originalDoc) != nil || json.Unmarshal(read(), &restoredDoc) != nil || len(originalDoc) != len(restoredDoc) {
		t.Fatal("invalid restored document")
	}
	for key, raw := range originalDoc {
		if compact(raw) != compact(restoredDoc[key]) {
			t.Fatalf("field changed: %s", key)
		}
	}
}

func TestWorkBuddyLegacyAndInvalidDocuments(t *testing.T) {
	f := newGlobalFixture(t)
	dir := filepath.Join(f.home, ".workbuddy")
	t.Setenv("WORKBUDDY_CONFIG_DIR", dir)
	path := filepath.Join(dir, "models.json")
	req := WorkBuddyRequest{Action: "apply", ProviderID: "fixture", Name: "Test", BaseURL: "https://example.test/chat/completions", APIKey: "fixture-key", Models: []WorkBuddyModel{{ID: "new"}}}
	for _, original := range []string{"", "\ufeff[]", `[{"id":"user"}]`, `{"availableModels":[]}`} {
		if err := os.MkdirAll(dir, 0700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, []byte(original), 0600); err != nil {
			t.Fatal(err)
		}
		if _, err := f.manager.WorkBuddyModels(req); err != nil {
			t.Fatal(err)
		}
		raw, err := os.ReadFile(path)
		if err != nil {
			t.Fatal(err)
		}
		var doc struct {
			Models          []map[string]any
			AvailableModels []string
		}
		if json.Unmarshal(raw, &doc) != nil || len(doc.AvailableModels) != 0 || doc.Models[len(doc.Models)-1]["url"] != req.BaseURL {
			t.Fatal("legacy document or URL corrupted")
		}
	}
	for _, original := range []string{"{", `{"models":{}}`, `{"availableModels":123}`} {
		if err := os.WriteFile(path, []byte(original), 0600); err != nil {
			t.Fatal(err)
		}
		if _, err := f.manager.WorkBuddyModels(req); err == nil {
			t.Fatal("malformed file accepted")
		}
		raw, err := os.ReadFile(path)
		if err != nil || string(raw) != original {
			t.Fatal("malformed file overwritten")
		}
	}
}

func TestWorkBuddyConnectionReportsProviderResponse(t *testing.T) {
	for _, tc := range []struct {
		name       string
		status     int
		body, want string
	}{
		{"success", 200, `{"data":[{"id":"text-a"}]}`, "ok"},
		{"invalid key", 401, `{}`, "auth"},
		{"service down", 503, `{}`, "service_error"},
		{"sign-in page", 200, "<html></html>", "service_error"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				if r.Method != "GET" || r.URL.Path != "/v1/models" || r.Header.Get("Authorization") != "Bearer fixture" {
					t.Error("wrong probe request")
				}
				w.WriteHeader(tc.status)
				_, _ = io.WriteString(w, tc.body)
			}))
			defer server.Close()
			s := WorkBuddyModelStatus{Managed: 1, probe: credential.BYOKSettings{BaseURL: server.URL + "/v1/chat/completions", Model: "text-a", APIKey: "fixture"}}
			if got := s.CheckConnection(context.Background(), server.Client()); got != tc.want {
				t.Errorf("got %s, want %s", got, tc.want)
			}
			raw, err := json.Marshal(s)
			if err != nil || strings.Contains(string(raw), "fixture") {
				t.Fatal("probe credentials in public metadata")
			}
			server.Close()
			if got := s.CheckConnection(context.Background(), server.Client()); got != "unreachable" {
				t.Errorf("offline: %s", got)
			}
		})
	}
}
