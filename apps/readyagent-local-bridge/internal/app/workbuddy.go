package app

import (
	"context"
	"errors"
	"os/exec"
	"runtime"

	"github.com/lightarrives/ReadyAgent/apps/readyagent-local-bridge/internal/configuration"
	"github.com/lightarrives/ReadyAgent/apps/readyagent-local-bridge/internal/credential"
	"github.com/lightarrives/ReadyAgent/apps/readyagent-local-bridge/internal/detect"
	"github.com/lightarrives/ReadyAgent/apps/readyagent-local-bridge/internal/launch"
	"github.com/lightarrives/ReadyAgent/apps/readyagent-local-bridge/internal/operation"
	"github.com/lightarrives/ReadyAgent/apps/readyagent-local-bridge/internal/rpc"
)

// WorkBuddy's model menu is additive. It has no CLI profile.
func WorkBuddyHandler(detector *detect.Detector, configs *configuration.Manager) rpc.WorkBuddyFunc {
	client := credential.NewSecureHTTPClient()
	return func(ctx context.Context, req configuration.WorkBuddyRequest) (any, error) {
		const target = detect.TargetWorkBuddyDesktop
		state, err := detector.Detect(ctx, target)
		if err != nil {
			return nil, err
		}
		result := map[string]any{"installation": state.UIState, "version": state.InstalledVersion, "can_install": true}
		if req.Action == "open" {
			installation, err := detector.ResolveInstallation(ctx, target, state.InstallationID)
			if err == nil {
				if runtime.GOOS == "windows" {
					cmd := exec.Command(installation.RealPath)
					if err = cmd.Start(); err == nil {
						err = cmd.Process.Release()
					}
				} else {
					err = launch.NewMacOSApplicationOpener()(ctx, installation.RealPath)
				}
			}
			if err != nil {
				return nil, operation.Fail("LCT-WORKBUDDY-LAUNCH-FAILED", err)
			}
			return result, nil
		}
		if req.Action == "apply" && state.UIState != detect.UIStateInstalledUnmanaged {
			return nil, operation.Fail("LCT-WORKBUDDY-CONFIG-NOT_INSTALLED", nil)
		}
		models, err := configs.WorkBuddyModels(req)
		if req.Action == "status" && err != nil {
			result["config_error"] = true
			return result, nil
		}
		if err != nil {
			code := "CONFIG_UNAVAILABLE"
			switch {
			case errors.Is(err, configuration.ErrWorkBuddyDuplicate):
				code = "MODEL_CONFLICT"
			case errors.Is(err, configuration.ErrPreconditionChanged):
				code = "CONFIG_CHANGED"
			case errors.Is(err, configuration.ErrInvalidInput):
				code = "INVALID_MODELS"
			}
			return nil, operation.Fail("LCT-WORKBUDDY-CONFIG-"+code, err)
		}
		result["models"] = models
		if state.UIState == detect.UIStateInstalledUnmanaged {
			result["connection"] = models.CheckConnection(ctx, client)
		}
		return result, nil
	}
}
