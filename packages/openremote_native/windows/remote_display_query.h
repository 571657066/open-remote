// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
