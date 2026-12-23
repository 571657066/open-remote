// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package hostio

const (
	MicrophoneControl = "microphone-control-v1"
	MicrophoneMedia   = "microphone-media-v1"
	MicrophoneMaxOpus = 1275
)

type MicrophoneMessage struct {
	Kind          string `json:"kind"`
	Epoch         uint32 `json:"epoch"`
	Error         string `json:"error,omitempty"`
	InstallDriver bool   `json:"installDriver,omitempty"`
}

func (m MicrophoneMessage) ValidRequest() bool {
	return m.Epoch != 0 && m.Error == "" && (m.Kind == "microphone-start" || m.Kind == "microphone-stop" && !m.InstallDriver)
}

func (m MicrophoneMessage) ValidResult() bool {
	if m.Epoch == 0 || m.InstallDriver {
		return false
	}
	switch m.Kind {
	case "microphone-ready", "microphone-setup":
		return m.Error == ""
	case "microphone-error":
		switch m.Error {
		case "no-virtual-device", "virtual-device-failed", "virtual-device-install-failed",
			"virtual-device-install-cancelled", "virtual-device-restart-required",
			"windows-virtual-device-missing", "windows-virtual-device-default-output", "windows-virtual-device-failed",
			"windows-virtual-device-restart-required":
			return true
		}
	}
	return false
}
