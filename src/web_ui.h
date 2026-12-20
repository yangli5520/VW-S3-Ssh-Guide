#pragma once

#include <Arduino.h>

const char INDEX_HTML[] PROGMEM = R"rawliteral(<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
<title>ID.4 S3 工具棒</title>
<style>
  :root{--bg:#0f172a;--card:#1e293b;--border:#334155;--text:#f8fafc;--muted:#94a3b8;--pri:#2563eb;--ok:#10b981;--warn:#f59e0b;--err:#ef4444}
  *{box-sizing:border-box;margin:0;padding:0;-webkit-tap-highlight-color:transparent}
  body{font-family:-apple-system,BlinkMacSystemFont,"PingFang SC","Microsoft YaHei",sans-serif;background:var(--bg);color:var(--text);padding:12px;max-width:560px;margin:0 auto;line-height:1.5}
  .hdr{background:var(--card);border:1px solid var(--border);border-radius:14px;padding:12px 14px;margin-bottom:12px}
  .hdr-top{display:flex;justify-content:space-between;align-items:center;gap:8px;margin-bottom:8px}
  .title{font-size:17px;font-weight:700}
  .badge{display:inline-flex;align-items:center;gap:6px;padding:4px 10px;border-radius:999px;font-size:12px;font-weight:600;background:#0b1220;border:1px solid var(--border)}
  .dot{width:8px;height:8px;border-radius:50%;background:var(--err)}
  .dot.ok{background:var(--ok)}
  .dot.busy{background:var(--warn);animation:pulse 1s infinite}
  @keyframes pulse{0%,100%{opacity:1}50%{opacity:.3}}
  .status-row{display:flex;justify-content:space-between;align-items:center;font-size:13px;color:var(--muted);gap:8px;flex-wrap:wrap}
  .prog-wrap{width:100%;height:6px;background:#0b1220;border-radius:3px;overflow:hidden;margin-top:8px;display:none}
  .prog-bar{height:100%;width:0%;background:var(--pri);transition:width .25s}
  .tabs{display:grid;grid-template-columns:repeat(3,1fr);gap:6px;margin-bottom:12px}
  .tab{padding:10px 6px;text-align:center;border-radius:10px;background:var(--card);border:1px solid var(--border);color:var(--muted);font-size:14px;font-weight:600;cursor:pointer}
  .tab.active{background:var(--pri);border-color:var(--pri);color:#fff}
  .panel{display:none}
  .panel.active{display:block}
  .card{background:var(--card);border:1px solid var(--border);border-radius:14px;padding:14px;margin-bottom:12px}
  .card h3{font-size:15px;margin-bottom:10px;display:flex;align-items:center;justify-content:space-between}
  .btn{width:100%;border:none;border-radius:12px;padding:14px;font-size:15px;font-weight:700;cursor:pointer;color:#fff;background:var(--pri);transition:opacity .15s}
  .btn:active{opacity:.82}
  .btn:disabled{opacity:.45;cursor:not-allowed}
  .btn-big{padding:18px 14px;font-size:17px;background:linear-gradient(135deg,#2563eb,#0284c7)}
  .btn-ok{background:#059669}
  .btn-warn{background:#d97706}
  .btn-err{background:var(--err)}
  .btn-sec{background:#334155;color:#f1f5f9;font-size:13px;padding:10px 8px}
  .grid2{display:grid;grid-template-columns:1fr 1fr;gap:8px}
  .grid4{display:grid;grid-template-columns:repeat(4,1fr);gap:6px}
  .tip{font-size:12px;color:var(--muted);margin-top:8px}
  .tip strong{color:#e2e8f0}
  .err-box{background:rgba(239,68,68,.12);border:1px solid rgba(239,68,68,.35);border-radius:10px;padding:10px;font-size:12px;color:#fecaca;margin-bottom:10px}
  label.lbl{display:block;font-size:12px;color:var(--muted);margin:10px 0 4px}
  select,input[type=text],input[type=password],textarea{width:100%;background:#0b1220;border:1px solid var(--border);border-radius:10px;padding:10px;color:var(--text);font-size:14px;font-family:inherit}
  textarea{font-family:ui-monospace,Consolas,monospace;font-size:13px;min-height:92px;resize:vertical}
  .chk{display:flex;align-items:flex-start;gap:8px;font-size:13px;color:#e2e8f0;margin:10px 0;cursor:pointer}
  .chk input{margin-top:3px;transform:scale(1.15)}
  .steps{font-size:13px;color:#cbd5e1;padding-left:18px}
  .steps li{margin-bottom:5px}
  .stop-btn{background:var(--err);color:#fff;border:none;border-radius:10px;padding:8px 12px;font-size:13px;font-weight:700;cursor:pointer;display:none}
  .toast{position:fixed;bottom:18px;left:50%;transform:translateX(-50%);background:#020617;border:1px solid var(--border);color:#fff;padding:10px 16px;border-radius:999px;font-size:13px;opacity:0;pointer-events:none;transition:opacity .2s;z-index:99;max-width:90%;text-align:center}
  .toast.show{opacity:1}
  details summary{cursor:pointer;font-size:14px;font-weight:600;color:#e2e8f0}
</style>
</head>
<body>

<div class="hdr">
  <div class="hdr-top">
    <div class="title">ID.4 S3-N16R8 工具棒 v1.1</div>
    <div class="badge"><span id="usbDot" class="dot"></span><span id="usbText">检测中...</span></div>
  </div>
  <div class="status-row">
    <div>状态：<strong id="stateText" style="color:#fff">空闲</strong> · <span id="authMode">免公钥临时直连</span></div>
    <button id="stopBtn" class="stop-btn" onclick="abortAll()">紧急停止</button>
  </div>
  <div id="progWrap" class="prog-wrap"><div id="progBar" class="prog-bar"></div></div>
</div>

<div class="tabs">
  <div class="tab active" onclick="switchTab(0)">一键 SSH</div>
  <div class="tab" onclick="switchTab(1)">虚拟键盘</div>
  <div class="tab" onclick="switchTab(2)">救砖与设置</div>
</div>

<!-- Tab 1: One-click Temp SSH -->
<div class="panel active" id="tab0">
  <div class="card">
    <button id="btnTempSsh" class="btn btn-big" onclick="startTempSsh()">一键开通临时 SSH（免固化·免公钥）</button>
    <div class="tip">
      <strong>作用范围：</strong>仅向车机内存 <code>/tmp</code> 与运行时 <code>iptables</code> 写入临时配置，不修改 <code>/lge</code> 或 <code>/data</code>。自动兼容 <code>3001</code> 等原厂占用 <code>22</code> 端口的固件（自动切至 <code>2222</code> 端口，不动原厂服务）。过程约 <strong>25~45 秒</strong>（以进度条到 100% 为准），期间切终端可能黑屏，也可能在 <code>3001</code> 上保持原厂界面静默执行，均属正常；重启车机即可清空本次临时配置。
    </div>
    <label class="chk">
      <input type="checkbox" id="autoReturnHmi" checked>
      <span>完成后自动发 <code>Ctrl+Alt+F7</code> 切回桌面（首次排错可取消勾选以在车机屏幕查看 <code>===ID4_SSH_READY:端口===</code>）</span>
    </label>
    <div class="grid2" style="margin-top:8px">
      <div>
        <label class="lbl" style="margin-top:0">切终端热键</label>
        <select id="consoleMode">
          <option value="0">Ctrl+Alt+F1（默认）</option>
          <option value="1">Alt+F3（个别固件）</option>
          <option value="2">不切终端（3001 静默直输）</option>
        </select>
      </div>
      <div>
        <label class="lbl" style="margin-top:0">打字速度</label>
        <select id="charDelay">
          <option value="15">标准 15ms（约25~30秒）</option>
          <option value="25">稳妥 25ms（约40~45秒）</option>
          <option value="10">快速 10ms（约20秒）</option>
        </select>
      </div>
    </div>
  </div>

  <div class="card">
    <h3>黑屏切回与重启复原</h3>
    <div class="grid2">
      <button class="btn btn-ok" onclick="returnHmi('ctrl_alt_f7')">切回原厂桌面 (F7)</button>
      <button class="btn btn-warn" onclick="rebootCar()">重启车机（清空临时状态）</button>
    </div>
    <div class="grid2" style="margin-top:8px">
      <button class="btn btn-sec" onclick="returnHmi('ctrl_alt_f2')">备选切回 Ctrl+Alt+F2</button>
      <button class="btn btn-sec" onclick="returnHmi('alt_f2')">备选切回 Alt+F2</button>
    </div>
  </div>

  <div class="card">
    <details open>
      <summary>4 步上车操作流程</summary>
      <ol class="steps" style="margin-top:8px">
        <li>挂 P 挡通电开机，<strong>先在车机屏幕打开 WiFi 热点</strong>（<code>My VW xxxx</code>），防止后续开热点刷新防火墙规则。</li>
        <li>将本板卡的 <strong>原生 USB-OTG 口</strong>（非 CH340 串口）插车机数据 Type-C 口，确认右上角显示绿色“已连接”。</li>
        <li>点击上方蓝色大按钮，等待进度条走到 <strong>100%</strong>。</li>
        <li>笔记本连上车机热点后，双击 <code>pc-tools\1-connect-ssh.bat</code> 免密直连，并先跑一次 <code>2-backup-inspect.bat</code> 备份探测。</li>
      </ol>
    </details>
  </div>
</div>

<!-- Tab 2: Virtual Keyboard -->
<div class="panel" id="tab1">
  <div class="card">
    <h3>自由文本输入（仅支持英文/数字/符号）</h3>
    <textarea id="kbText" placeholder="请输入英文命令或 ASCII 字符（不支持中文字符）..."></textarea>
    <div class="grid2" style="margin-top:8px">
      <button class="btn btn-sec" onclick="sendText(false)">仅发送文本</button>
      <button class="btn" onclick="sendText(true)">发送并回车</button>
    </div>
  </div>

  <div class="card">
    <h3>常用组合键与控制键</h3>
    <div class="grid4">
      <button class="btn btn-sec" onclick="sendKey('ctrl_alt_f1')">Ctrl+Alt+F1</button>
      <button class="btn btn-sec" onclick="sendKey('alt_f3')">Alt+F3</button>
      <button class="btn btn-sec" onclick="sendKey('ctrl_alt_f7')">Ctrl+Alt+F7</button>
      <button class="btn btn-sec" onclick="sendKey('ctrl_alt_f2')">Ctrl+Alt+F2</button>
      <button class="btn btn-sec" onclick="sendKey('ctrl_c')">Ctrl+C</button>
      <button class="btn btn-sec" onclick="sendKey('enter')">Enter</button>
      <button class="btn btn-sec" onclick="sendKey('tab')">Tab</button>
      <button class="btn btn-sec" onclick="sendKey('esc')">ESC</button>
    </div>
  </div>

  <div class="card">
    <h3>终端排错命令（结果输出在车机控制台屏幕）</h3>
    <div class="grid2">
      <button class="btn btn-sec" onclick="quickCmd('id')">查看当前权限 (id)</button>
      <button class="btn btn-sec" onclick="quickCmd('ip a | grep 10.173')">查看热点 IP</button>
      <button class="btn btn-sec" onclick="quickCmd('netstat -lnt | grep :22')">检查 22/2222 端口</button>
      <button class="btn btn-sec" onclick="quickCmd('cat /tmp/id4_ssh/log')">查看 SSH 日志</button>
    </div>
  </div>
</div>

<!-- Tab 3: Rescue & Settings -->
<div class="panel" id="tab2">
  <div class="card">
    <h3>常规一键还原备份（仅限已在车机留存备份时）</h3>
    <div class="tip" style="margin-top:0;margin-bottom:8px">
      仅搜索车机本地 <code>/data/lge/wlan_startup.sh.orig</code>（或 <code>.bak</code> / <code>wlan.installbak</code>），不读取电脑备份。若未做固化，直接重启车机即可，无需使用此功能。
    </div>
    <label class="chk">
      <input type="checkbox" id="chkRescueOnce">
      <span>我确认车机 <code>/data/lge/</code> 下存在备份，需要还原 <code>wlan_startup.sh</code> 并重启</span>
    </label>
    <button class="btn btn-warn" onclick="rescueOnce()">执行一键还原备份并重启</button>
  </div>

  <div class="card">
    <h3>无限重启自动抢窗救砖（紧急模式）</h3>
    <div class="err-box">
      仅在车机陷入无限重启时开启！开启后每次车机重枚举 USB 最多尝试 2 次抢窗还原（第 4s 与 10s）。断电重启 S3 后本开关自动解除。
    </div>
    <label class="chk">
      <input type="checkbox" id="chkArmConfirm">
      <span>我确认车机已发生无限重启，武装自动抢窗救砖</span>
    </label>
    <div class="grid2">
      <button class="btn btn-err" onclick="setRescueArm(true)">开启抢窗救砖</button>
      <button class="btn btn-sec" onclick="setRescueArm(false)">关闭抢窗救砖</button>
    </div>
  </div>

  <div class="card">
    <h3>可选安全设置（掉电保存）</h3>
    <label class="lbl">临时 SSH 公钥（仅用于本工具启动的 /tmp/id4_ssh，留空 = 免公钥直连）</label>
    <textarea id="pubKeyInput" style="min-height:66px" placeholder="留空即免公钥；如需启用，请粘贴 ssh-ed25519 AAAA..."></textarea>
    <label class="lbl">工具棒管理 WiFi 密码（8~63 位 ASCII，留空表示不修改）</label>
    <input type="password" id="apPassInput" placeholder="当前默认：id4s3tool888">
    <div class="grid2" style="margin-top:10px">
      <button class="btn" onclick="saveSettings()">保存设置</button>
      <button class="btn btn-sec" onclick="clearPubKey()">清空公钥切回免密</button>
    </div>
  </div>
</div>

<div id="toast" class="toast"></div>

<script>
let syncedPrefs = false;

function showToast(msg){
  const t = document.getElementById('toast');
  t.textContent = msg;
  t.classList.add('show');
  clearTimeout(window._tt);
  window._tt = setTimeout(()=>t.classList.remove('show'), 3200);
}

function switchTab(idx){
  document.querySelectorAll('.tab').forEach((el,i)=>el.classList.toggle('active', i===idx));
  document.querySelectorAll('.panel').forEach((el,i)=>el.classList.toggle('active', i===idx));
}

async function postForm(url, params){
  const body = new URLSearchParams(params || {});
  const res = await fetch(url, {method:'POST', headers:{'Content-Type':'application/x-www-form-urlencoded'}, body});
  const data = await res.json().catch(()=>({ok:false,msg:'响应解析失败'}));
  if(data.msg) showToast(data.msg);
  refreshStatus();
  return data;
}

async function refreshStatus(){
  try{
    const res = await fetch('/api/status');
    const s = await res.json();
    const dot = document.getElementById('usbDot');
    const utxt = document.getElementById('usbText');
    dot.className = 'dot ' + (s.busy ? 'busy' : (s.usbMounted ? 'ok' : ''));
    utxt.textContent = s.usbMounted ? '已连接车机 USB' : '未连接 USB (请插OTG口)';
    document.getElementById('stateText').textContent = s.stateText || '空闲';
    document.getElementById('authMode').textContent = s.hasPubKey ? '公钥认证模式' : '免公钥临时直连';
    document.getElementById('stopBtn').style.display = (s.busy || s.rescueArmed) ? 'inline-block' : 'none';
    const pw = document.getElementById('progWrap');
    const pb = document.getElementById('progBar');
    if(s.busy){
      pw.style.display = 'block';
      pb.style.width = (s.progress || 0) + '%';
    } else {
      pw.style.display = 'none';
      pb.style.width = '0%';
    }
    document.getElementById('btnTempSsh').disabled = s.busy;
    if(!syncedPrefs){
      document.getElementById('consoleMode').value = String(s.consoleMode ?? 0);
      document.getElementById('charDelay').value = String(s.charDelay ?? 15);
      if(s.pubKey) document.getElementById('pubKeyInput').value = s.pubKey;
      syncedPrefs = true;
    }
  }catch(e){}
}

function startTempSsh(){
  postForm('/api/temp-ssh', {
    consoleMode: document.getElementById('consoleMode').value,
    charDelay: document.getElementById('charDelay').value,
    autoReturn: document.getElementById('autoReturnHmi').checked ? '1' : '0'
  });
}

function returnHmi(key){
  postForm('/api/return-hmi', {key});
}

function rebootCar(){
  if(!confirm('确定向车机发送 reboot 指令吗？车机将重启并清空本次 /tmp 临时状态。')) return;
  postForm('/api/reboot-car', {
    consoleMode: document.getElementById('consoleMode').value,
    charDelay: document.getElementById('charDelay').value
  });
}

function sendText(withEnter){
  const text = document.getElementById('kbText').value;
  if(!text){ showToast('请先输入内容'); return; }
  postForm('/api/type', {
    text,
    enter: withEnter ? '1' : '0',
    charDelay: document.getElementById('charDelay').value
  });
}

function sendKey(key){
  postForm('/api/key', {key});
}

function quickCmd(cmd){
  postForm('/api/type', {
    text: cmd,
    enter: '1',
    charDelay: document.getElementById('charDelay').value
  });
}

function rescueOnce(){
  if(!document.getElementById('chkRescueOnce').checked){
    showToast('请先勾选上方确认框');
    return;
  }
  if(!confirm('确定执行还原备份并重启车机？')) return;
  postForm('/api/rescue-once', {
    consoleMode: document.getElementById('consoleMode').value,
    charDelay: document.getElementById('charDelay').value
  });
}

function setRescueArm(arm){
  if(arm && !document.getElementById('chkArmConfirm').checked){
    showToast('请先勾选确认车机已陷入无限重启');
    return;
  }
  postForm('/api/rescue-arm', {arm: arm ? '1' : '0'});
}

function abortAll(){
  postForm('/api/abort', {});
}

function saveSettings(){
  const apPass = document.getElementById('apPassInput').value.trim();
  if(apPass.length > 0 && (apPass.length < 8 || apPass.length > 63)){
    showToast('WiFi 密码需为 8~63 位 ASCII 字符');
    return;
  }
  postForm('/api/settings', {
    pubKey: document.getElementById('pubKeyInput').value.trim(),
    apPass,
    consoleMode: document.getElementById('consoleMode').value,
    charDelay: document.getElementById('charDelay').value
  });
}

function clearPubKey(){
  document.getElementById('pubKeyInput').value = '';
  saveSettings();
}

refreshStatus();
setInterval(refreshStatus, 1000);
</script>
</body>
</html>
)rawliteral";
