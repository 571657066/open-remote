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

const code = new URLSearchParams(location.hash.slice(1)).get("scan");
if (location.hash) history.replaceState(null, "", location.pathname);
const status = document.querySelector("#status");
const request = document.querySelector("#request");
const form = document.querySelector("#approve");
const submit = document.querySelector("#submit");
const cancel = document.querySelector("#cancel");
const codeField = document.querySelector("#code-field");
let ticket = "";

async function api(path, options) {
  const response = await fetch(path, {
    method: options.method || "POST",
    cache: "no-store",
    credentials: "omit",
    redirect: "error",
    headers: {
      "Content-Type": "application/json",
      ...(options.token ? {Authorization: "Bearer " + options.token} : {})
    },
    body: options.body === undefined ? undefined : JSON.stringify(options.body)
  });
  if (response.status === 204) return null;
  const result = await response.json();
  if (!response.ok) throw new Error(result.error || "请求失败，请重试");
  return result;
}

async function displayRequest() {
  if (!code || !/^[a-f0-9]{48}$/.test(code)) {
    status.textContent = "请扫描桌面登录窗口中的二维码。";
    return;
  }
  try {
    const info = await api("/api/accounts/qr/info", {body: {code}});
    if (info.approved) {
      status.textContent = "此次扫码已经确认，可以返回桌面。";
      return;
    }
    const names = {macos: "macOS", windows: "Windows", android: "Android", linux: "Linux"};
    document.querySelector("#device").textContent = info.device.name + " · " + names[info.device.platform];
    document.querySelector("#check").textContent = info.check;
    status.textContent = "";
    request.hidden = false;
  } catch (error) {
    status.textContent = error.message || "无法读取登录请求。";
  }
}

form.addEventListener("submit", async (event) => {
  event.preventDefault();
  submit.disabled = true;
  cancel.disabled = true;
  const fields = new FormData(form);
  status.textContent = "";
  let session = null;
  try {
    if (ticket) {
      session = await api("/api/accounts/login/2fa", {body: {ticket, code: String(fields.get("code") || "").trim()}});
      ticket = "";
    } else {
      const result = await api("/api/accounts/login", {body: {user: fields.get("user"), password: fields.get("password")}});
      if (result.twoFactorRequired) {
        // The account has two-factor sign-in on: ask for the code next.
        ticket = result.ticket;
        form.elements.password.value = "";
        form.elements.password.required = false;
        codeField.hidden = false;
        form.elements.code.required = true;
        form.elements.code.focus();
        status.textContent = "请输入身份验证器中的 6 位验证码。";
        return;
      }
      session = result;
    }
    form.elements.password.value = "";
    form.elements.password.required = true;
    form.elements.code.value = "";
    codeField.hidden = true;
    form.elements.code.required = false;
    await api("/api/accounts/qr/approve", {token: session.token, body: {code}});
    request.hidden = true;
    status.textContent = "已授权登录，可以返回桌面。";
  } catch (error) {
    if (ticket && /超时|锁定/.test(error.message || "")) {
      ticket = "";
      codeField.hidden = true;
      form.elements.code.required = false;
      form.elements.code.value = "";
      form.elements.password.required = true;
    }
    status.textContent = error.message || "无法确认登录，请重试。";
  } finally {
    if (session) api("/api/account/session", {method: "DELETE", token: session.token}).catch(() => {});
    submit.disabled = false;
    cancel.disabled = false;
  }
});

cancel.addEventListener("click", () => {
  form.reset();
  ticket = "";
  codeField.hidden = true;
  form.elements.code.required = false;
  form.elements.password.required = true;
  request.hidden = true;
  status.textContent = "已取消。你可以关掉此页面。";
});

displayRequest();
