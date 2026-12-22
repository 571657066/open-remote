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

#pragma once

#include <cstdint>
#include <vector>

namespace openremote_native::virtual_display {

// The two counts are capacities on input and actual lengths on success.
template <class Path, class Mode, class Query>
long ReadDisplayConfig(std::uint32_t paths, std::uint32_t modes, std::vector<Path>& path_buffer,
                       std::vector<Mode>& mode_buffer, Query query) {
  // Even with no active paths, QueryDisplayConfig rejects null arrays.
  // Still perform the query so a hotplug or an API error is not lost.
  if (!paths) paths = 1;
  if (!modes) modes = 1;
  path_buffer.resize(paths);
  mode_buffer.resize(modes);
  const long result = query(&paths, path_buffer.data(), &modes, mode_buffer.data());
  if (result == 0) {
    path_buffer.resize(paths);
    mode_buffer.resize(paths ? modes : 0);
  }
  return result;
}

}  // namespace openremote_native::virtual_display
