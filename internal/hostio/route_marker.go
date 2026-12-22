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

// The marker binds an IDR to the current route transaction and phase.
// It is a user_data_unregistered SEI NAL in the same access unit as the IDR.
// Keep the existing marker ID for peers running older clients.
var routeUUID = []byte("ORRouteMarker001")

func MarkRouteFrame(frame []byte, id, phase string) []byte {
	if !ValidDisplayID(id) || (phase != "staged" && phase != "commit" && phase != "rollback") || !ContainsIDR(frame) {
		return frame
	}
	kind := byte('c')
	if phase == "staged" {
		kind = 's'
	} else if phase == "rollback" {
		kind = 'r'
	}
	marker := seiMarker(frame, routeUUID, append([]byte{kind}, id...))
	return append(append(make([]byte, 0, len(frame)+len(marker)), marker...), frame...)
}

func RouteFrameID(frame []byte) (string, string) {
	var id, phase string
	seiPayloads(frame, routeUUID, func(body []byte) bool {
		if len(body) < 2 || !ValidDisplayID(string(body[1:])) {
			return false
		}
		switch body[0] {
		case 's':
			phase = "staged"
		case 'c':
			phase = "commit"
		case 'r':
			phase = "rollback"
		default:
			return false
		}
		id = string(body[1:])
		return true
	})
	return id, phase
}
