// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
