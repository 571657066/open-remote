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

package signal

import (
	"net/http"
	"os"
	"regexp"
)

var updateAsset = regexp.MustCompile(`^(latest\.json|[A-Za-z0-9][A-Za-z0-9._-]{0,94}\.zip)$`)

func (b *broker) macUpdate(w http.ResponseWriter, r *http.Request) {
	architecture, asset := r.PathValue("architecture"), r.PathValue("asset")
	if (architecture != "arm64" && architecture != "x86_64") || !updateAsset.MatchString(asset) {
		http.NotFound(w, r)
		return
	}
	root, err := os.OpenRoot(b.config.UpdatesDirectory)
	if err != nil {
		http.NotFound(w, r)
		return
	}
	defer root.Close()
	file, err := root.Open(architecture + "/" + asset)
	if err != nil {
		http.NotFound(w, r)
		return
	}
	defer file.Close()
	stat, err := file.Stat()
	if err != nil || !stat.Mode().IsRegular() {
		http.NotFound(w, r)
		return
	}
	http.ServeContent(w, r, asset, stat.ModTime(), file)
}
