package configuration

import (
	"bytes"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"

	"github.com/lightarrives/ReadyAgent/apps/readyagent-local-bridge/internal/credential"
)

var ErrWorkBuddyDuplicate = errors.New("WorkBuddy model ID already exists")
var errWorkBuddyDocument = errors.New("invalid WorkBuddy models document")

const maxWorkBuddyBytes = 8 << 20

type WorkBuddyRequest struct {
	Action     string           `json:"action"`
	ProviderID string           `json:"provider_id,omitempty"`
	Name       string           `json:"name,omitempty"`
	BaseURL    string           `json:"base_url,omitempty"`
	APIKey     string           `json:"api_key,omitempty"`
	Models     []WorkBuddyModel `json:"models,omitempty"`
}

type WorkBuddyModel struct {
	ID        string `json:"id"`
	Tools     bool   `json:"supportsToolCall,omitempty"`
	Images    bool   `json:"supportsImages,omitempty"`
	Reasoning bool   `json:"supportsReasoning,omitempty"`
}

type WorkBuddyModelStatus struct {
	// The probe uses the settings WorkBuddy actually reads. Never include them in RPC output.
	probe      credential.BYOKSettings
	ProviderID string `json:"provider_id,omitempty"`
	Name       string `json:"name,omitempty"`
	Managed    int    `json:"managed"`
	Other      int    `json:"other"`
}

func (m *Manager) workBuddyPath() string {
	dir := strings.TrimSpace(os.Getenv("WORKBUDDY_CONFIG_DIR"))
	if dir == "" {
		dir = filepath.Join(m.homeDir, ".workbuddy")
	}
	return filepath.Join(dir, "models.json")
}

func readWorkBuddyDocument(content []byte) (map[string]json.RawMessage, []json.RawMessage, error) {
	content = bytes.TrimSpace(bytes.TrimPrefix(content, []byte{0xef, 0xbb, 0xbf}))
	doc := map[string]json.RawMessage{}
	var models []json.RawMessage
	if len(content) == 0 || bytes.Equal(content, []byte("null")) {
		return doc, models, nil
	}
	if content[0] == '[' {
		doc["models"] = content
	} else if json.Unmarshal(content, &doc) != nil || doc == nil {
		return nil, nil, errWorkBuddyDocument
	}
	if raw := doc["models"]; raw != nil && json.Unmarshal(raw, &models) != nil {
		return nil, nil, errWorkBuddyDocument
	}
	return doc, models, nil
}

func (m *Manager) WorkBuddyModels(req WorkBuddyRequest) (WorkBuddyModelStatus, error) {
	var status WorkBuddyModelStatus
	path := m.workBuddyPath()
	before, err := m.snapshot(path, false)
	if err != nil {
		return status, err
	}
	doc, models, err := readWorkBuddyDocument(before.Bytes)
	if err != nil {
		return status, err
	}
	kept := make([]json.RawMessage, 0, len(models))
	foreign := map[string]bool{}
	removed := map[string]bool{}
	for _, raw := range models {
		var item struct {
			ID       string `json:"id"`
			Provider string `json:"readyagentProviderId"`
			Name     string `json:"name"`
			URL      string `json:"url"`
			APIKey   string `json:"apiKey"`
		}
		if err := json.Unmarshal(raw, &item); err != nil || item.ID == "" {
			return status, errWorkBuddyDocument
		}
		if item.Provider == "" {
			kept = append(kept, raw)
			foreign[item.ID] = true
			status.Other++
			continue
		}
		status.probe = credential.BYOKSettings{BaseURL: item.URL, APIKey: item.APIKey, Model: item.ID}
		status.Managed++
		status.ProviderID = item.Provider
		status.Name = item.Name
		removed[item.ID] = true
	}
	if req.Action == "status" || (req.Action == "remove" && status.Managed == 0) {
		return status, nil
	}
	if req.Action != "apply" && req.Action != "remove" {
		return status, ErrInvalidInput
	}
	status = WorkBuddyModelStatus{Other: status.Other}
	added := map[string]bool{}
	if req.Action == "apply" {
		if strings.TrimSpace(req.ProviderID) == "" || strings.TrimSpace(req.Name) == "" || len(req.Models) == 0 {
			return status, ErrInvalidInput
		}
		url := strings.TrimRight(req.BaseURL, "/")
		if !strings.HasSuffix(url, "/chat/completions") {
			url += "/chat/completions"
		}
		totalBytes := 0
		for _, model := range req.Models {
			if !credential.ValidBYOK(credential.BYOKSettings{BaseURL: url, Model: model.ID, APIKey: req.APIKey}) {
				return status, ErrInvalidInput
			}
			if foreign[model.ID] || added[model.ID] {
				return status, ErrWorkBuddyDuplicate
			}
			added[model.ID] = true
			entry := struct {
				WorkBuddyModel
				Name       string `json:"name"`
				Vendor     string `json:"vendor"`
				URL        string `json:"url"`
				APIKey     string `json:"apiKey"`
				ProviderID string `json:"readyagentProviderId"`
			}{model, req.Name, req.Name, url, req.APIKey, req.ProviderID}
			raw, err := json.Marshal(entry)
			if err != nil {
				return status, err
			}
			totalBytes += len(raw)
			if totalBytes > maxWorkBuddyBytes {
				return status, ErrInvalidInput
			}
			kept = append(kept, raw)
		}
		status.probe = credential.BYOKSettings{BaseURL: url, Model: req.Models[0].ID, APIKey: req.APIKey}
		status.ProviderID = req.ProviderID
		status.Name = req.Name
		status.Managed = len(req.Models)
	}
	if raw := doc["availableModels"]; raw != nil {
		var available []string
		if json.Unmarshal(raw, &available) != nil {
			return status, errWorkBuddyDocument
		}
		// An empty allowlist means show all models, including built-ins.
		if len(available) > 0 {
			next := make([]string, 0, len(available))
			seen := map[string]bool{}
			for _, id := range available {
				if removed[id] && !added[id] && !foreign[id] {
					continue
				}
				next = append(next, id)
				seen[id] = true
			}
			for _, model := range req.Models {
				if added[model.ID] && !seen[model.ID] {
					next = append(next, model.ID)
				}
			}
			doc["availableModels"], err = json.Marshal(next)
			if err != nil {
				return status, err
			}
		}
	}
	doc["models"], err = json.Marshal(kept)
	if err != nil {
		return status, err
	}
	out, err := json.MarshalIndent(doc, "", "  ")
	if err != nil {
		return status, err
	}
	return status, m.atomicWriteCAS(path, append(out, '\n'), 0600, before)
}
