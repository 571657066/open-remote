// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package agent

import (
	"slices"
	"testing"

	"github.com/pepedd864/open-remote/internal/hostio"
	"github.com/pion/webrtc/v4"
)

// A viewer that cannot verify its HEVC decoder still offers the codec for a
// manual attempt. The host may send it then, but a session never starts with
// it.
func TestVideoCandidatesSeparateVerifiedFromTry(t *testing.T) {
	answer := "v=0\r\no=- 1 2 IN IP4 127.0.0.1\r\ns=-\r\nt=0 0\r\n" +
		"m=video 9 UDP/TLS/RTP/SAVPF 116 102\r\na=mid:0\r\n" +
		"a=rtpmap:116 H265/90000\r\na=rtpmap:102 H264/90000\r\n"
	answer = hostio.AdvertiseCodecs(answer, []string{hostio.CodecH264})
	answer = hostio.AdvertiseTryCodecs(answer, []string{hostio.CodecH265})
	description := webrtc.SessionDescription{Type: webrtc.SDPTypeAnswer, SDP: answer}
	config := Config{Codecs: []string{hostio.CodecH265, hostio.CodecH264}}

	all, err := candidatesForVideoLine(&description, config, "0")
	if err != nil {
		t.Fatalf("candidates: %v", err)
	}
	if !slices.Contains(all, hostio.CodecH265) || !slices.Contains(all, hostio.CodecH264) {
		t.Fatalf("candidates = %v, want h265 and h264", all)
	}
	verified, err := verifiedCandidatesForVideoLine(&description, config, "0")
	if err != nil {
		t.Fatalf("verified candidates: %v", err)
	}
	if slices.Contains(verified, hostio.CodecH265) {
		t.Fatalf("verified = %v, want no h265", verified)
	}
	if !slices.Contains(verified, hostio.CodecH264) {
		t.Fatalf("verified = %v, want h264", verified)
	}
}

// A viewer that verified its HEVC decoder may start a session with H.265.
func TestVideoCandidatesVerifiedHevc(t *testing.T) {
	answer := "v=0\r\no=- 1 2 IN IP4 127.0.0.1\r\ns=-\r\nt=0 0\r\n" +
		"m=video 9 UDP/TLS/RTP/SAVPF 116 102\r\na=mid:0\r\n" +
		"a=rtpmap:116 H265/90000\r\na=rtpmap:102 H264/90000\r\n"
	answer = hostio.AdvertiseCodecs(answer, []string{hostio.CodecH265, hostio.CodecH264})
	description := webrtc.SessionDescription{Type: webrtc.SDPTypeAnswer, SDP: answer}
	config := Config{Codecs: []string{hostio.CodecH265, hostio.CodecH264}}

	verified, err := verifiedCandidatesForVideoLine(&description, config, "0")
	if err != nil {
		t.Fatalf("verified candidates: %v", err)
	}
	if !slices.Contains(verified, hostio.CodecH265) {
		t.Fatalf("verified = %v, want h265", verified)
	}
}
