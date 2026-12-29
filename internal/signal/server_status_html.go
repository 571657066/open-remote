// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package signal

const serverStatusHTML = `<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>OpenRemote 服务状态</title>
<style>
  :root { color-scheme: light; }
  * { box-sizing: border-box; }
  body { margin: 0; background: #f4f6f9; color: #1f2937; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", "PingFang SC", "Microsoft YaHei", sans-serif; font-size: 14px; line-height: 1.5; }
  .wrap { max-width: 1220px; margin: 0 auto; padding: 22px 24px 40px; }
  .top { display: flex; align-items: center; justify-content: space-between; gap: 12px; flex-wrap: wrap; margin-bottom: 18px; }
  .brand { display: flex; align-items: center; gap: 12px; }
  .logo { width: 42px; height: 42px; border-radius: 11px; background: linear-gradient(135deg,#2563eb,#06b6d4); color: #fff; display: flex; align-items: center; justify-content: center; font-weight: 700; font-size: 20px; }
  h1 { font-size: 20px; margin: 0; font-weight: 650; }
  .sub { color: #6b7280; font-size: 12.5px; margin-top: 2px; }
  .row { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; }
  .badge { display: inline-flex; align-items: center; gap: 6px; padding: 4px 11px; border-radius: 999px; font-size: 12.5px; font-weight: 600; background: #dcfce7; color: #166534; }
  .badge .dot { width: 7px; height: 7px; border-radius: 50%; background: #16a34a; }
  .badge.gray { background: #f3f4f6; color: #4b5563; }
  .badge.orange { background: #ffedd5; color: #9a3412; }
  .badge.red { background: #fee2e2; color: #991b1b; }
  .badge.blue { background: #dbeafe; color: #1e40af; }
  .card { background: #fff; border: 1px solid #e5e7eb; border-radius: 12px; padding: 18px 20px; margin-bottom: 16px; box-shadow: 0 1px 2px rgba(0,0,0,.03); }
  .cards { display: grid; grid-template-columns: repeat(auto-fit, minmax(200px, 1fr)); gap: 14px; margin-bottom: 16px; }
  .stat { background: #fff; border: 1px solid #e5e7eb; border-radius: 12px; padding: 15px 17px; }
  .stat .k { color: #6b7280; font-size: 12.5px; }
  .stat .v { font-size: 25px; font-weight: 700; margin: 4px 0 2px; color: #111827; }
  .stat .u { font-size: 13px; font-weight: 500; color: #6b7280; }
  .stat .n { font-size: 12px; color: #6b7280; word-break: break-all; }
  .card-h { display: flex; align-items: center; justify-content: space-between; gap: 10px; flex-wrap: wrap; margin-bottom: 12px; }
  h2 { font-size: 15.5px; margin: 0; font-weight: 650; }
  button { font: inherit; cursor: pointer; border: 1px solid #d1d5db; background: #fff; color: #374151; border-radius: 7px; padding: 6px 12px; font-size: 13px; transition: background .15s; }
  button:hover { background: #f3f4f6; }
  button.primary { background: #2563eb; border-color: #2563eb; color: #fff; }
  button.primary:hover { background: #1d4ed8; }
  button.sm { padding: 3px 9px; font-size: 12px; }
  button:disabled { opacity: .5; cursor: not-allowed; }
  select, input[type=text] { font: inherit; font-size: 13px; padding: 7px 10px; border: 1px solid #d1d5db; border-radius: 7px; background: #fff; color: #111827; outline: none; }
  input[type=text]:focus { border-color: #2563eb; box-shadow: 0 0 0 3px rgba(37,99,235,.12); }
  .table-box { overflow-x: auto; }
  table { width: 100%; border-collapse: collapse; font-size: 13px; }
  th, td { text-align: left; padding: 10px 10px; border-bottom: 1px solid #f0f2f5; white-space: nowrap; vertical-align: top; }
  th { color: #6b7280; font-weight: 600; background: #fafbfc; font-size: 12.5px; }
  td.wrapcol { white-space: normal; min-width: 180px; max-width: 340px; color: #4b5563; }
  .empty { text-align: center; color: #9ca3af; padding: 26px 0; }
  .tabs { display: inline-flex; background: #f3f4f6; border-radius: 8px; padding: 3px; gap: 2px; }
  .tabs button { border: none; background: transparent; padding: 5px 12px; border-radius: 6px; color: #4b5563; }
  .tabs button.on { background: #fff; color: #111827; font-weight: 600; box-shadow: 0 1px 2px rgba(0,0,0,.08); }
  .muted { color: #6b7280; font-size: 12.5px; }
  .mono { font-family: ui-monospace, SFMono-Regular, Consolas, monospace; font-size: 12.5px; }
  .logdir-bar { display: flex; gap: 8px; flex-wrap: wrap; align-items: center; margin: 10px 0 8px; }
  .logdir-bar input { flex: 1; min-width: 260px; }
  pre { background: #0f172a; color: #e2e8f0; border-radius: 8px; padding: 12px 14px; font-size: 12px; line-height: 1.55; max-height: 320px; overflow: auto; margin: 12px 0 0; white-space: pre-wrap; word-break: break-all; font-family: ui-monospace, Consolas, monospace; }
  .pager { display: flex; align-items: center; justify-content: flex-end; gap: 10px; margin-top: 12px; color: #6b7280; font-size: 12.5px; }
  .toast { position: fixed; top: 18px; left: 50%; transform: translateX(-50%); background: #111827; color: #fff; padding: 9px 18px; border-radius: 8px; font-size: 13px; box-shadow: 0 6px 20px rgba(0,0,0,.2); opacity: 0; pointer-events: none; transition: opacity .2s; z-index: 100; max-width: 90vw; }
  .toast.show { opacity: 1; }
  .toast.err { background: #b91c1c; }
  .modal-mask { position: fixed; inset: 0; background: rgba(15,23,42,.42); display: none; align-items: center; justify-content: center; z-index: 90; padding: 20px; }
  .modal-mask.open { display: flex; }
  .modal { background: #fff; border-radius: 12px; width: 620px; max-width: 100%; max-height: 80vh; display: flex; flex-direction: column; box-shadow: 0 20px 50px rgba(0,0,0,.25); }
  .modal-h { padding: 15px 18px; border-bottom: 1px solid #e5e7eb; display: flex; justify-content: space-between; align-items: center; }
  .modal-b { padding: 14px 18px; overflow-y: auto; flex: 1; }
  .modal-f { padding: 12px 18px; border-top: 1px solid #e5e7eb; display: flex; justify-content: flex-end; gap: 8px; }
  .ditem { display: flex; align-items: center; gap: 10px; padding: 9px 10px; border-radius: 7px; cursor: pointer; }
  .ditem:hover { background: #f3f6ff; }
  .dicon { color: #d97706; font-size: 17px; }
  .kv { display: grid; grid-template-columns: repeat(auto-fit, minmax(240px, 1fr)); gap: 8px 20px; margin-top: 10px; font-size: 12.5px; color: #4b5563; }
</style>
</head>
<body>
<div class="wrap">
  <div class="top">
    <div class="brand">
      <div class="logo">OR</div>
      <div>
        <h1>OpenRemote 服务状态</h1>
        <div class="sub" id="verLine">正在读取服务信息…</div>
      </div>
    </div>
    <div class="row">
      <span class="badge" id="runBadge"><span class="dot"></span>服务运行正常</span>
      <button onclick="refreshAll(true)">立即刷新</button>
    </div>
  </div>

  <div class="cards">
    <div class="stat"><div class="k">在线设备</div><div class="v" id="sOnline">—</div><div class="n" id="sUptime">运行时长 —</div></div>
    <div class="stat"><div class="k">当前远控会话</div><div class="v" id="sSess">0</div><div class="n" id="sPaths">直连 0 · 中继 0</div></div>
    <div class="stat"><div class="k">信令连接数</div><div class="v"><span id="sConn">—</span> <span class="u" id="sConnLim"></span></div><div class="n">WebSocket 长连接占用</div></div>
    <div class="stat"><div class="k">飞牛统一网关通道</div><div class="v" style="font-size:19px" id="sSock">检测中…</div><div class="n mono" id="sEntry">入口 /app/openremote</div></div>
  </div>

  <div class="card" id="activeCard" style="display:none">
    <div class="card-h"><h2>正在进行中的连接</h2><span class="muted" id="activeNote"></span></div>
    <div class="table-box"><table>
      <thead><tr><th>已连接时长</th><th>被控设备</th><th>主控方</th><th>类型</th><th>线路</th><th>延迟</th><th>上行 / 下行速率</th></tr></thead>
      <tbody id="activeBody"></tbody>
    </table></div>
  </div>

  <div class="card">
    <div class="card-h">
      <h2>连接记录</h2>
      <div class="row">
        <div class="tabs" id="recTabs">
          <button data-f="session" class="on" onclick="setFilter('session')">远控连接</button>
          <button data-f="login" onclick="setFilter('login')">登录记录</button>
          <button data-f="all" onclick="setFilter('all')">全部事件</button>
        </div>
        <button class="sm" onclick="loadRecords()">刷新记录</button>
      </div>
    </div>
    <div class="muted" style="margin-bottom:8px">读取服务端已有审计日志快照，不在连接链路上做任何同步写盘；连接过程零额外开销。</div>
    <div class="table-box">
      <table>
        <thead><tr><th>时间</th><th>类型</th><th>账号</th><th>主控 / 操作人</th><th>被控设备</th><th>主控 IP / 被控 IP</th><th>时长</th><th style="min-width:180px">详情</th></tr></thead>
        <tbody id="recBody"><tr><td colspan="8" class="empty">正在加载…</td></tr></tbody>
      </table>
    </div>
    <div class="pager">
      <span id="pgInfo">共 0 条</span>
      <button class="sm" id="pgPrev" onclick="pageBy(-1)">上一页</button>
      <button class="sm" id="pgNext" onclick="pageBy(1)">下一页</button>
    </div>
  </div>

  <div class="card">
    <div class="card-h"><h2>日志目录与本地日志文件</h2><span class="muted">保存在 NAS 本地目录，容器重启/覆盖升级不丢失</span></div>
    <div class="kv">
      <div>当前目录（NAS 路径）：<strong class="mono" id="curNasDir">—</strong></div>
      <div>server.log 大小：<span id="szSrv">—</span>　connections.log 大小：<span id="szConn">—</span></div>
    </div>
    <div class="muted" style="margin-top:8px">默认 <span class="mono">/data</span> 对应飞牛应用数据目录下的 <span class="mono">data</span> 文件夹；也可选择 <span class="mono">/vol1/...</span> 等任意 NAS 本地文件夹。修改立即生效，无需重启。</div>
    <div class="logdir-bar">
      <input type="text" id="logDirInput" placeholder="例如 /vol1/1000/openremote-logs 或 /data/logs" autocomplete="off">
      <button onclick="openPicker()">浏览 NAS 目录…</button>
      <button class="primary" id="btnSaveDir" onclick="saveLogDir()">保存并应用</button>
    </div>
    <div class="row" style="margin-top:12px">
      <button class="sm" onclick="showTail('server')">预览服务日志</button>
      <button class="sm" onclick="showTail('connections')">预览连接日志</button>
      <button class="sm" onclick="downloadLog('server')">下载服务日志到电脑本地</button>
      <button class="sm" onclick="downloadLog('connections')">下载连接记录到电脑本地</button>
    </div>
    <pre id="logPreview">点击上方「预览」可在此查看最近日志，或点「下载」保存到电脑本地目录。</pre>
  </div>

  <div class="muted" style="text-align:center;margin-top:18px">页面每 10 秒自动刷新一次状态（页面最小化时暂停） · 通过飞牛通行证 Cookie 鉴权访问</div>
</div>

<div class="modal-mask" id="pickerMask" onclick="if(event.target===this)closePicker()">
  <div class="modal">
    <div class="modal-h"><strong>选择 NAS 本地日志目录</strong><button class="sm" onclick="closePicker()">关闭</button></div>
    <div class="modal-b">
      <div class="row" style="margin-bottom:8px">
        <button class="sm" onclick="browseTo(pickerParent)">返回上一级</button>
        <span class="mono muted" id="pickerPath">根目录</span>
      </div>
      <div id="pickerList"></div>
    </div>
    <div class="modal-f">
      <button onclick="closePicker()">取消</button>
      <button class="primary" onclick="choosePickerDir()">选择当前目录</button>
    </div>
  </div>
</div>

<div class="toast" id="toast"></div>

<script>
(function(){
  var p = location.pathname.replace(/\/+$/, "");
  if (p.slice(-14) === "/server-status") p = p.slice(0, -14);
  var BASE = p;
  var API = BASE + "/server-status/api";
  window.__entryText = location.origin + (BASE || "");

  window.state = { filter: "session", offset: 0, limit: 30, total: 0, pickerPath: "", pickerParent: "" };

  function esc(s) {
    return String(s == null ? "" : s).replace(/[&<>"']/g, function(c) {
      return {"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c];
    });
  }
  function fmtDur(sec) {
    sec = Math.max(0, parseInt(sec || 0, 10));
    var d = Math.floor(sec / 86400), h = Math.floor(sec % 86400 / 3600), m = Math.floor(sec % 3600 / 60), s = sec % 60;
    if (d) return d + "天" + h + "小时";
    if (h) return h + "小时" + m + "分";
    if (m) return m + "分" + s + "秒";
    return s + "秒";
  }
  function fmtBps(v) {
    v = Number(v || 0);
    if (v >= 1000000) return (v / 1000000).toFixed(1) + " Mbps";
    if (v >= 1000) return Math.round(v / 1000) + " kbps";
    return v + " bps";
  }
  function fmtSize(n) {
    n = Number(n || 0);
    if (n >= 1048576) return (n / 1048576).toFixed(1) + " MB";
    if (n >= 1024) return (n / 1024).toFixed(1) + " KB";
    return n + " B";
  }
  function pathLabel(x) {
    if (x === "lan") return "局域网直连";
    if (x === "wan") return "公网直连";
    if (x === "relay") return "中继连接";
    return x || "协商中";
  }
  function showToast(msg, isErr) {
    var t = document.getElementById("toast");
    t.textContent = msg;
    t.className = "toast show" + (isErr ? " err" : "");
    setTimeout(function(){ t.className = "toast"; }, 3600);
  }
  window.showToast = showToast;

  function api(path, opts) {
    return fetch(API + path, opts).then(function(r) {
      return r.json().catch(function(){ return {}; }).then(function(j) {
        if (!r.ok || (j && j.error)) throw new Error((j && j.error) || ("HTTP " + r.status));
        return j;
      });
    });
  }

  window.loadOverview = function() {
    return api("/overview").then(function(d) {
      document.getElementById("verLine").textContent = "版本 " + (d.version || "未知") + " · 已运行 " + fmtDur(d.uptimeSec);
      document.getElementById("sOnline").textContent = d.onlineDevices;
      document.getElementById("sUptime").textContent = "最长单次会议 " + Math.round((d.maxSessionSec || 0) / 3600) + " 小时 · 24 小时不间断服务";
      document.getElementById("sSess").textContent = d.activeSessions;
      var pa = d.paths || {};
      document.getElementById("sPaths").textContent = "直连 " + (pa.direct || 0) + " · 中继 " + (pa.relay || 0);
      document.getElementById("sConn").textContent = d.connections;
      document.getElementById("sConnLim").textContent = "/ " + d.connectionLimit;
      document.getElementById("sSock").textContent = d.socketPath ? (d.socketReady ? "已就绪 (app.sock)" : "等待 socket 创建") : "TCP 模式";
      document.getElementById("sEntry").textContent = "当前入口：" + window.__entryText;

      var ac = document.getElementById("activeCard");
      if (d.sessions && d.sessions.length) {
        ac.style.display = "";
        document.getElementById("activeNote").textContent = "共 " + d.sessions.length + " 路进行中，实时刷新";
        document.getElementById("activeBody").innerHTML = d.sessions.map(function(s) {
          return "<tr><td>" + esc(fmtDur(s.durationSec)) + "</td>" +
            "<td>" + esc(s.hostName || s.hostDevice || s.hostUser) + "<div class='muted'>" + esc(s.hostIp || "") + "</div></td>" +
            "<td>" + esc(s.viewerName || s.viewerUser || "—") + "<div class='muted'>" + esc(s.viewerIp || "") + "</div></td>" +
            "<td>" + esc(s.modeLabel || s.mode) + "</td>" +
            "<td>" + esc(pathLabel(s.path)) + "</td>" +
            "<td>" + (s.rttMs ? esc(s.rttMs) + " ms" : "—") + "</td>" +
            "<td>" + esc(fmtBps(s.upBps)) + " / " + esc(fmtBps(s.downBps)) + "</td></tr>";
        }).join("");
      } else {
        ac.style.display = "none";
      }

      var lg = d.log || {};
      document.getElementById("curNasDir").textContent = lg.nasDir || lg.dir || "默认目录";
      document.getElementById("szSrv").textContent = fmtSize(lg.sizes && lg.sizes.serverLog);
      document.getElementById("szConn").textContent = fmtSize(lg.sizes && lg.sizes.connectionsLog);
      var inp = document.getElementById("logDirInput");
      if (document.activeElement !== inp && inp.value === "") inp.placeholder = lg.nasDir || lg.dir || "/data/logs";
    }).catch(function(e) {
      var b = document.getElementById("runBadge");
      b.className = "badge red";
      b.innerHTML = "状态读取失败：" + esc(e.message);
    });
  };

  window.loadRecords = function() {
    return api("/records?filter=" + encodeURIComponent(state.filter) + "&offset=" + state.offset + "&limit=" + state.limit)
      .then(function(d) {
        state.total = d.total || 0;
        var rows = (d.events || []).map(function(e) {
          var cls = e.type === "session_start" ? "badge" : (e.type === "session_end" ? "badge gray" : (e.type === "login_failed" ? "badge orange" : (e.type === "login" ? "badge blue" : "badge gray")));
          var ips = [];
          if (e.viewerIp) ips.push("主控 " + esc(e.viewerIp));
          if (e.hostIp) ips.push("被控 " + esc(e.hostIp));
          if (!ips.length && e.ip) ips.push(esc(e.ip));
          return "<tr>" +
            "<td class='mono'>" + esc(e.timeText) + "</td>" +
            "<td><span class='" + cls + "'>" + esc(e.typeLabel) + "</span></td>" +
            "<td>" + esc(e.user || "—") + "</td>" +
            "<td>" + esc(e.actor || "—") + "</td>" +
            "<td>" + esc(e.device || "—") + "</td>" +
            "<td class='mono'>" + (ips.join("<br>") || "—") + "</td>" +
            "<td>" + esc(e.durationText) + "</td>" +
            "<td class='wrapcol'>" + esc(e.detail || "—") + "</td></tr>";
        }).join("");
        document.getElementById("recBody").innerHTML = rows || "<tr><td colspan='8' class='empty'>暂无相关记录，产生远程连接后会自动出现在这里</td></tr>";
        var pages = Math.max(1, Math.ceil(state.total / state.limit));
        var cur = Math.floor(state.offset / state.limit) + 1;
        document.getElementById("pgInfo").textContent = "共 " + state.total + " 条 · 第 " + cur + "/" + pages + " 页";
        document.getElementById("pgPrev").disabled = state.offset <= 0;
        document.getElementById("pgNext").disabled = state.offset + state.limit >= state.total;
      }).catch(function(e) {
        document.getElementById("recBody").innerHTML = "<tr><td colspan='8' class='empty'>读取失败：" + esc(e.message) + "</td></tr>";
      });
  };

  window.setFilter = function(f) {
    state.filter = f; state.offset = 0;
    var btns = document.getElementById("recTabs").querySelectorAll("button");
    for (var i = 0; i < btns.length; i++) btns[i].className = btns[i].getAttribute("data-f") === f ? "on" : "";
    loadRecords();
  };
  window.pageBy = function(dir) {
    var next = state.offset + dir * state.limit;
    if (next < 0 || next >= state.total) return;
    state.offset = next;
    loadRecords();
  };
  window.refreshAll = function(manual) {
    return Promise.all([loadOverview(), loadRecords()]).then(function(){ if (manual) showToast("已刷新"); });
  };

  window.showTail = function(name) {
    api("/log-tail?name=" + name).then(function(d) {
      document.getElementById("logPreview").textContent = d.text || "（空）";
    }).catch(function(e){ showToast(e.message, true); });
  };
  window.downloadLog = function(name) {
    var a = document.createElement("a");
    a.href = API + "/log-download?name=" + name;
    a.download = "";
    document.body.appendChild(a);
    a.click();
    setTimeout(function(){ a.remove(); }, 1000);
    showToast("已开始下载日志到电脑本地目录");
  };

  window.saveLogDir = function() {
    var inp = document.getElementById("logDirInput");
    var val = inp.value.trim();
    if (!val) {
      var cur = document.getElementById("curNasDir").textContent.trim();
      val = cur;
    }
    if (!val || val.indexOf("/") !== 0) { showToast("请输入以 / 开头的 NAS 路径，或点击「浏览 NAS 目录」选择", true); return; }
    var btn = document.getElementById("btnSaveDir");
    btn.disabled = true; btn.textContent = "正在应用…";
    api("/log-dir", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ path: val }) })
      .then(function(d) {
        showToast("日志目录已切换为 " + (d.nasDir || d.dir));
        inp.value = "";
        inp.placeholder = d.nasDir || d.dir;
        loadOverview();
        showTail("server");
      }).catch(function(e) { showToast(e.message, true); })
      .finally(function(){ btn.disabled = false; btn.textContent = "保存并应用"; });
  };

  window.openPicker = function() {
    document.getElementById("pickerMask").className = "modal-mask open";
    browseTo("");
  };
  window.closePicker = function() { document.getElementById("pickerMask").className = "modal-mask"; };
  window.browseTo = function(dir) {
    api("/browse?dir=" + encodeURIComponent(dir || "")).then(function(d) {
      state.pickerPath = d.path || "";
      state.pickerParent = d.parent || "";
      document.getElementById("pickerPath").textContent = d.path || "NAS 根目录（请选择存储空间文件夹）";
      var list = (d.dirs || []).map(function(it) {
        return "<div class='ditem' data-p='" + esc(it.path) + "'>" +
          "<span class='dicon'>▸</span><span><strong>" + esc(it.name) + "</strong> <span class='muted'>" + esc(it.label || it.path) + "</span></span></div>";
      }).join("");
      document.getElementById("pickerList").innerHTML = list || "<div class='empty'>此目录下没有可进入的子文件夹</div>";
    }).catch(function(e) { showToast(e.message, true); });
  };
  document.getElementById("pickerList").addEventListener("click", function(ev) {
    var el = ev.target;
    while (el && el !== this && !(el.getAttribute && el.getAttribute("data-p"))) el = el.parentNode;
    if (el && el !== this) browseTo(el.getAttribute("data-p"));
  });
  window.choosePickerDir = function() {
    var chosen = state.pickerPath || "/data/logs";
    document.getElementById("logDirInput").value = chosen;
    closePicker();
    saveLogDir();
  };

  refreshAll(false);
  setInterval(function() { if (!document.hidden) refreshAll(false); }, 10000);
})();
</script>
</body>
</html>`
