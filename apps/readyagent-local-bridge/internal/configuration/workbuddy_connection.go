package configuration

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"strings"
	"time"

	"github.com/lightarrives/ReadyAgent/apps/readyagent-local-bridge/internal/credential"
)

// Probe read-only service metadata without starting a conversation. The official
// desktop service exposes its public configuration without an account token.
func (s WorkBuddyModelStatus) CheckConnection(ctx context.Context, client *http.Client) string {
	url := "https://www.workbuddy.cn/v3/config"
	if s.Managed > 0 {
		if !credential.ValidBYOK(s.probe) || !strings.HasSuffix(s.probe.BaseURL, "/chat/completions") {
			return "invalid_config"
		}
		url = strings.TrimSuffix(s.probe.BaseURL, "/chat/completions") + "/models"
	}
	ctx, cancel := context.WithTimeout(ctx, 6*time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		return "invalid_config"
	}
	req.Header.Set("Accept", "application/json")
	if s.Managed > 0 {
		req.Header.Set("Authorization", "Bearer "+s.probe.APIKey)
	}
	resp, err := client.Do(req)
	if err != nil {
		return "unreachable"
	}
	defer resp.Body.Close()
	if resp.StatusCode == http.StatusUnauthorized || resp.StatusCode == http.StatusForbidden {
		return "auth"
	}
	if resp.StatusCode != http.StatusOK {
		return "service_error"
	}

	body := io.LimitReader(resp.Body, 4<<20)
	if s.Managed > 0 {
		var result struct {
			Data *[]struct {
				ID string `json:"id"`
			} `json:"data"`
		}
		if json.NewDecoder(body).Decode(&result) != nil || result.Data == nil {
			return "service_error"
		}
	} else {
		var result struct {
			Code *int                       `json:"code"`
			Data map[string]json.RawMessage `json:"data"`
		}
		if json.NewDecoder(body).Decode(&result) != nil || result.Code == nil || *result.Code != 0 || result.Data == nil {
			return "service_error"
		}
	}
	return "ok"
}
