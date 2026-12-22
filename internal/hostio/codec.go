// SPDX-License-Identifier: CPAL-1.0
// OpenRemote original portions only. See THIRD_PARTY.md.
// The contents of this file are subject to the Common Public Attribution License Version
// 1.0 (the "License"); you may not use this file except in compliance with the License.
// You may obtain a copy of the License at https://opensource.org/license/CPAL-1.0. The
// License is based on the Mozilla Public License Version 1.1 but Sections 14 and 15 have
// been added to cover use of software over a computer network and provide for limited
// attribution for the Original Developer. In addition, Exhibit A has been modified to be
// consistent with Exhibit B.
// Software distributed under the License is distributed on an "AS IS" basis, WITHOUT
// WARRANTY OF ANY KIND, either express or implied. See the License for the specific
// language governing rights and limitations under the License.
// The Original Code is OpenRemote (original portions only).
// The Original Developer is not the Initial Developer and is __________. If left blank,
// the Original Developer is the Initial Developer.
// The Initial Developer of the Original Code is pepedd864. All portions of the code
// written by pepedd864 are Copyright (c) 2026 pepedd864. All Rights Reserved.
// Contributor ______________________.

package hostio

import (
	"slices"
	"strings"
)

// Video codec negotiation. The host offers every codec pion knows; the
// viewer appends the ones its native decoder can handle to its answer as a
// session attribute (unknown attributes are ignored by WebRTC), and the host
// checks for common codecs and always provides the H.264 baseline. An
// answer without the attribute (an older viewer) gets H.264.
// Keep the existing attribute name for peers running older clients.
const codecAttribute = "a=x-openremote-codecs:"

// Adaptive application-layer FEC negotiation. Mirrors codecAttribute: the
// viewer appends a=x-openremote-fec:<scheme> to its SDP answer (unknown
// attributes are ignored by older hosts and browsers), and the host opens the
// unordered, zero-retransmit PR-SCTP data channel FECChannel only when both
// sides support the scheme.
const (
	fecAttribute = "a=x-openremote-fec:"
	FECChannel   = "fec-v1"
	FECXOR1      = "xor1"
	FECHeaderLen = 16
	FECVersion   = 1
)

// AdvertiseFEC adds a=x-openremote-fec:<scheme> to a session description after t=.
func AdvertiseFEC(sdp, scheme string) string {
	if scheme == "" {
		return sdp
	}
	line := fecAttribute + scheme + "\r\n"
	if i := strings.Index(sdp, "\nt="); i >= 0 {
		if end := strings.Index(sdp[i+1:], "\n"); end >= 0 {
			at := i + 1 + end + 1
			return sdp[:at] + line + sdp[at:]
		}
	}
	return sdp
}

// AdvertisedFEC reads what AdvertiseFEC added (empty string if absent).
func AdvertisedFEC(sdp string) string {
	for _, line := range strings.Split(sdp, "\n") {
		if rest, ok := strings.CutPrefix(strings.TrimRight(line, "\r"), fecAttribute); ok {
			return strings.TrimSpace(strings.ToLower(rest))
		}
	}
	return ""
}

const (
	CodecH264    = "h264"
	CodecH265    = "h265"
	CodecAV1     = "av1"
	CodecHEVC444 = "h265-444"
	CodecHEVCHDR = "h265-hdr"
)

func IsHEVCColor(codec string) bool     { return codec == CodecHEVC444 || codec == CodecHEVCHDR }
func IsAdvancedColor(codec string) bool { return IsHEVCColor(codec) || IsColorCodec(codec) }

// ParseCodecs reads a comma separated list ("h265,h264"), keeping known
// codecs once each, in order.
func ParseCodecs(list string) []string {
	var codecs []string
	for _, name := range strings.FieldsFunc(strings.ToLower(list), func(r rune) bool { return r == ',' || r == ' ' }) {
		if name != CodecAuto && ValidCodecPreference(name) && !slices.Contains(codecs, name) {
			codecs = append(codecs, name)
		}
	}
	return codecs
}

// AdvertiseCodecs adds [codecs] to a session description, after its t= line.
func AdvertiseCodecs(sdp string, codecs []string) string {
	if len(codecs) == 0 {
		return sdp
	}
	line := codecAttribute + strings.Join(codecs, ",") + "\r\n"
	if i := strings.Index(sdp, "\nt="); i >= 0 {
		if end := strings.Index(sdp[i+1:], "\n"); end >= 0 {
			at := i + 1 + end + 1
			return sdp[:at] + line + sdp[at:]
		}
	}
	return sdp
}

// AdvertisedCodecs reads what AdvertiseCodecs added (nil: nothing).
func AdvertisedCodecs(sdp string) []string {
	for _, line := range strings.Split(sdp, "\n") {
		if rest, ok := strings.CutPrefix(strings.TrimRight(line, "\r"), codecAttribute); ok {
			return ParseCodecs(rest)
		}
	}
	return nil
}

// CompatibleVideoCodecs lists the shared native codecs. H.264 is the
// baseline for legacy viewers that do not advertise a decoder list.
func CompatibleVideoCodecs(host, viewer []string) []string {
	var codecs []string
	for _, codec := range []string{CodecAV1, CodecH265, CodecHEVC444, CodecHEVCHDR} {
		if slices.Contains(host, codec) && slices.Contains(viewer, codec) {
			codecs = append(codecs, codec)
		}
	}
	return append(codecs, CodecH264)
}

const CodecAuto = "auto"
const CodecNormalColor = "normal"

type VideoCodecOption struct {
	Codec    string `json:"codec"`
	Hardware bool   `json:"hardware,omitempty"`
}

func ValidCodecPreference(codec string) bool {
	return codec == CodecAuto || codec == CodecH264 || codec == CodecH265 || codec == CodecAV1 || IsAdvancedColor(codec)
}

func ValidCodecRequest(m QualityMessage) bool {
	return ValidQualityID(m.ID) && (m.Kind == "set-codec" && (ValidCodecPreference(m.Preference) || m.Preference == CodecNormalColor) ||
		(m.Kind == "codec-received" || m.Kind == "codec-presented" && IsAdvancedColor(m.Codec)) && ValidCodecPreference(m.Codec) && m.Codec != CodecAuto)
}
