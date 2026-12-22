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

"use strict";

// Raw sort keys are independent of table formatting. IP keys are fixed-width
// hexadecimal so IPv6 does not lose precision in a JavaScript Number.
const adminSort = (() => {
  function ipKey(address) {
    if (!address) return null;
    if (!address.includes(":")) {
      return "4" + address.split(".").map(v => Number(v).toString(16).padStart(2, "0")).join("");
    }
    const [left, right] = address.split("::");
    const a = left ? left.split(":") : [];
    const b = right ? right.split(":") : [];
    return "6" + [...a, ...Array(8 - a.length - b.length).fill("0"), ...b]
      .map(v => v.padStart(4, "0")).join("").toLowerCase();
  }

  function next(previous, field, numeric) {
    const first = numeric ? "desc" : "asc";
    if (previous?.field !== field) return {field, order: first};
    if (previous.order !== first) return null;
    return {field, order: first === "asc" ? "desc" : "asc"};
  }

  function sort(rows, state, key) {
    if (!state) return rows;
    const empty = v => v == null || v === "" || v === "未知" || v === "—" || v === "unknown";
    const ip = state.field.endsWith("Ip");
    const keyed = rows.map(row => {
      const value = key(row);
      return {row, value: empty(value) ? null : ip ? ipKey(value) : value};
    });
    keyed.sort(({value: a}, {value: b}) => {
      if (a === b) return 0;
      if (a === null) return 1;
      if (b === null) return -1;
      if (ip && a[0] !== b[0]) return a[0] < b[0] ? -1 : 1;
      const diff = ip ? (a < b ? -1 : 1) : typeof a === "string"
        ? a.localeCompare(b, "zh", {numeric: true}) : a - b;
      return state.order === "desc" ? -diff : diff;
    });
    return keyed.map(item => item.row);
  }
  return {next, sort};
})();
if (typeof module !== "undefined") module.exports = adminSort;
