// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package hostio

// StartupTiming contains elapsed milliseconds measured on the host, starting
// at receipt of the connection request. No clock synchronization is needed.
type StartupTiming struct {
	ApprovalSent       int64  `json:"approvalSentMs"`
	Accepted           int64  `json:"acceptedMs"`
	OfferSent          int64  `json:"offerSentMs"`
	AnswerReceived     int64  `json:"answerReceivedMs"`
	PeerConnected      int64  `json:"peerConnectedMs"`
	CaptureReady       *int64 `json:"captureReadyMs,omitempty"`
	FirstEncoded       *int64 `json:"firstEncodedMs,omitempty"`
	FirstSampleWritten *int64 `json:"firstSampleWrittenMs,omitempty"`
}

func (t *StartupTiming) Valid() bool {
	if t == nil {
		return false
	}
	previous := int64(0)
	for _, elapsed := range []int64{t.ApprovalSent, t.Accepted, t.OfferSent, t.AnswerReceived, t.PeerConnected} {
		if elapsed < previous || elapsed > 180_000 {
			return false
		}
		previous = elapsed
	}
	if t.CaptureReady != nil && (*t.CaptureReady < t.PeerConnected || *t.CaptureReady > 180_000) {
		return false
	}
	if t.FirstEncoded == nil || t.FirstSampleWritten == nil {
		return t.FirstEncoded == nil && t.FirstSampleWritten == nil
	}
	return *t.FirstEncoded >= t.PeerConnected && *t.FirstSampleWritten >= *t.FirstEncoded && *t.FirstSampleWritten <= 180_000
}
