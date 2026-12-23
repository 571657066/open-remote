// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package hostio

// Input diagnostics contain counts only. They never contain key codes, text
// or pointer coordinates.
type ViewerInputDiagnostics struct {
	Received    uint64 `json:"received"`
	Sent        uint64 `json:"sent"`
	Invalid     uint64 `json:"invalid"`
	Switching   uint64 `json:"switching"`
	ChannelDown uint64 `json:"channelDown"`
	Backlog     uint64 `json:"backlog"`
	SendFailed  uint64 `json:"sendFailed"`
}

type NativeInputDiagnostics struct {
	Received      uint64 `json:"received"`
	ToInjector    uint64 `json:"toInjector"`
	InjectorReady bool   `json:"injectorReady"`
}

type HostInputDiagnostics struct {
	Received  uint64                  `json:"received"`
	Forwarded uint64                  `json:"forwarded"`
	Rejected  uint64                  `json:"rejected"`
	Fenced    uint64                  `json:"fenced"`
	PipeError uint64                  `json:"pipeError"`
	Switching bool                    `json:"switching"`
	Native    *NativeInputDiagnostics `json:"native,omitempty"`
}
