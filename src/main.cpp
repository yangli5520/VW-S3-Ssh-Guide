#include <Arduino.h>
#include <WiFi.h>
#include <WebServer.h>
#include <DNSServer.h>
#include <Preferences.h>
#include <MD5Builder.h>
#include "USB.h"
#include "USBHIDKeyboard.h"
#include "mbedtls/base64.h"
#include "mbedtls/sha256.h"

#if __has_include("mbedtls/version.h")
#include "mbedtls/version.h"
#endif
#if __has_include("mbedtls/build_info.h")
#include "mbedtls/build_info.h"
#endif

#if __has_include("tusb.h")
#include "tusb.h"
#define HAS_TUD_MOUNTED 1
#else
#define HAS_TUD_MOUNTED 0
#endif

#include "config.h"
#include "car_scripts.h"
#include "web_ui.h"

USBHIDKeyboard Keyboard;
WebServer server(80);
DNSServer dnsServer;
Preferences prefs;

enum JobType : uint8_t {
  JOB_NONE = 0,
  JOB_TEMP_SSH,
  JOB_RETURN_HMI,
  JOB_REBOOT_CAR,
  JOB_TYPE_TEXT,
  JOB_SEND_KEY,
  JOB_RESCUE_ONCE
};

// Shared runtime state protected by stateMutex
SemaphoreHandle_t stateMutex;
volatile bool usbEventMounted = false;
volatile bool usbMounted = false;
volatile uint32_t usbMountEpoch = 0;
volatile bool abortRequested = false;
volatile bool rescueArmed = false;

bool jobBusy = false;
uint8_t jobProgress = 0;
String stateText = "空闲";
uint32_t pendingRestartAt = 0;

// Queued job parameters (protected by stateMutex)
JobType pendingJob = JOB_NONE;
String pendingText;
String pendingKeyName;
bool pendingEnter = false;
bool pendingAutoReturn = true;
uint8_t pendingConsoleMode = DEFAULT_CONSOLE_MODE;
uint16_t pendingCharDelay = DEFAULT_CHAR_DELAY_MS;

// Persistent NVS settings (protected by stateMutex)
String cfgPubKey;
String cfgApPass;
uint8_t cfgConsoleMode = DEFAULT_CONSOLE_MODE;
uint16_t cfgCharDelay = DEFAULT_CHAR_DELAY_MS;

// ---------------- Helpers ----------------

void setStatus(const String& text, uint8_t progress, bool busy) {
  if (xSemaphoreTake(stateMutex, pdMS_TO_TICKS(100)) == pdTRUE) {
    stateText = text;
    jobProgress = progress;
    jobBusy = busy;
    xSemaphoreGive(stateMutex);
  }
}

void setLed(uint8_t r, uint8_t g, uint8_t b) {
  neopixelWrite(PIN_RGB_LED, r, g, b);
}

bool waitAbortable(uint32_t ms) {
  uint32_t start = millis();
  while (millis() - start < ms) {
    if (abortRequested) return false;
    vTaskDelay(pdMS_TO_TICKS(15));
  }
  return !abortRequested;
}

bool isPrintableAsciiText(const String& s, bool allowNewlines) {
  for (size_t i = 0; i < s.length(); ++i) {
    uint8_t c = static_cast<uint8_t>(s[i]);
    if (allowNewlines && (c == '\n' || c == '\r' || c == '\t')) continue;
    if (c < 0x20 || c > 0x7E) return false;
  }
  return true;
}

String jsonEscape(const String& src) {
  String out;
  out.reserve(src.length() + 8);
  for (size_t i = 0; i < src.length(); ++i) {
    char c = src[i];
    if (c == '\\') out += "\\\\";
    else if (c == '"') out += "\\\"";
    else if (c == '\n') out += "\\n";
    else if (c == '\r') out += "\\r";
    else if (c == '\t') out += "\\t";
    else if (static_cast<uint8_t>(c) >= 32) out += c;
  }
  return out;
}

String computeSha256Hex(const String& input) {
  uint8_t hash[32];
  const uint8_t* data = reinterpret_cast<const uint8_t*>(input.c_str());
  size_t len = input.length();
#if defined(MBEDTLS_VERSION_NUMBER) && MBEDTLS_VERSION_NUMBER >= 0x03000000
  mbedtls_sha256(data, len, hash, 0);
#else
  mbedtls_sha256_ret(data, len, hash, 0);
#endif
  char hex[65];
  for (int i = 0; i < 32; ++i) {
    snprintf(hex + i * 2, 3, "%02x", hash[i]);
  }
  hex[64] = '\0';
  return String(hex);
}

String computeMd5Hex(const String& input) {
  MD5Builder md5;
  md5.begin();
  md5.add(input);
  md5.calculate();
  return md5.toString();
}

String encodeBase64(const String& input) {
  size_t srcLen = input.length();
  size_t outMax = ((srcLen + 2) / 3) * 4 + 4;
  uint8_t* outBuf = static_cast<uint8_t*>(malloc(outMax));
  if (!outBuf) return String();
  size_t outLen = 0;
  int rc = mbedtls_base64_encode(
      outBuf, outMax, &outLen,
      reinterpret_cast<const uint8_t*>(input.c_str()), srcLen);
  String res;
  if (rc == 0) {
    outBuf[outLen] = '\0';
    res = String(reinterpret_cast<const char*>(outBuf));
  }
  free(outBuf);
  return res;
}

uint16_t estimateTempSshSeconds(const String& pubKey, uint16_t charDelay) {
  String script = buildTempSshScript(pubKey);
  size_t b64Len = ((script.length() + 2) / 3) * 4;
  size_t totalChars = b64Len + 380;
  uint32_t ms = static_cast<uint32_t>(totalChars) * charDelay + 7500;
  return static_cast<uint16_t>((ms + 999) / 1000);
}

// ---------------- USB Events & HID Primitives (Core 1 only) ----------------

static void usbEventCallback(void* arg, esp_event_base_t event_base, int32_t event_id, void* event_data) {
  if (event_base == ARDUINO_USB_EVENTS) {
    if (event_id == ARDUINO_USB_STARTED_EVENT || event_id == ARDUINO_USB_RESUME_EVENT) {
      usbEventMounted = true;
    } else if (event_id == ARDUINO_USB_STOPPED_EVENT || event_id == ARDUINO_USB_SUSPEND_EVENT) {
      usbEventMounted = false;
    }
  }
}

bool sendShortcut(const String& name) {
  Keyboard.releaseAll();
  if (name == "ctrl_alt_f1") {
    Keyboard.press(KEY_LEFT_CTRL);
    Keyboard.press(KEY_LEFT_ALT);
    Keyboard.press(KEY_F1);
    delay(80);
  } else if (name == "alt_f3") {
    Keyboard.press(KEY_LEFT_ALT);
    Keyboard.press(KEY_F3);
    delay(80);
  } else if (name == "ctrl_alt_f7") {
    Keyboard.press(KEY_LEFT_CTRL);
    Keyboard.press(KEY_LEFT_ALT);
    Keyboard.press(KEY_F7);
    delay(80);
  } else if (name == "ctrl_alt_f2") {
    Keyboard.press(KEY_LEFT_CTRL);
    Keyboard.press(KEY_LEFT_ALT);
    Keyboard.press(KEY_F2);
    delay(80);
  } else if (name == "alt_f2") {
    Keyboard.press(KEY_LEFT_ALT);
    Keyboard.press(KEY_F2);
    delay(80);
  } else if (name == "ctrl_c") {
    Keyboard.press(KEY_LEFT_CTRL);
    Keyboard.press('c');
    delay(60);
  } else if (name == "ctrl_u") {
    Keyboard.press(KEY_LEFT_CTRL);
    Keyboard.press('u');
    delay(60);
  } else if (name == "enter") {
    Keyboard.write(KEY_RETURN);
    return true;
  } else if (name == "tab") {
    Keyboard.write(KEY_TAB);
    return true;
  } else if (name == "esc") {
    Keyboard.write(KEY_ESC);
    return true;
  } else {
    return false;
  }
  Keyboard.releaseAll();
  return true;
}

bool typeStringSlow(const String& text, uint16_t charDelayMs, uint8_t progStart = 0, uint8_t progEnd = 0) {
  size_t len = text.length();
  for (size_t i = 0; i < len; ++i) {
    if (abortRequested) {
      Keyboard.releaseAll();
      return false;
    }
    uint8_t c = static_cast<uint8_t>(text[i]);
    if (c == '\r') continue;
    if (c == '\n') {
      Keyboard.write(KEY_RETURN);
      if (!waitAbortable(charDelayMs + 25)) {
        Keyboard.releaseAll();
        return false;
      }
    } else if (c == '\t') {
      Keyboard.write(KEY_TAB);
      if (!waitAbortable(charDelayMs)) {
        Keyboard.releaseAll();
        return false;
      }
    } else if (c >= 0x20 && c <= 0x7E) {
      Keyboard.write(c);
      if (!waitAbortable(charDelayMs)) {
        Keyboard.releaseAll();
        return false;
      }
    }
    if (progEnd > progStart && (i % 32 == 0)) {
      uint8_t p = progStart + static_cast<uint8_t>((i * (progEnd - progStart)) / (len ? len : 1));
      if (xSemaphoreTake(stateMutex, pdMS_TO_TICKS(10)) == pdTRUE) {
        jobProgress = p;
        xSemaphoreGive(stateMutex);
      }
    }
  }
  Keyboard.releaseAll();
  return true;
}

bool enterRootConsole(uint8_t consoleMode, uint16_t charDelay) {
  if (consoleMode == 0) {
    sendShortcut("ctrl_alt_f1");
    if (!waitAbortable(900)) return false;
  } else if (consoleMode == 1) {
    sendShortcut("alt_f3");
    if (!waitAbortable(900)) return false;
  }

  // Clear line with Ctrl+U + Ctrl+C without submitting an empty login attempt
  sendShortcut("ctrl_u");
  if (!waitAbortable(150)) return false;
  sendShortcut("ctrl_c");
  if (!waitAbortable(400)) return false;

  // Send root + Enter + Enter to satisfy both "login:" and empty password prompts
  if (!typeStringSlow("root\n", charDelay)) return false;
  if (!waitAbortable(800)) return false;
  Keyboard.write(KEY_RETURN);
  if (!waitAbortable(400)) return false;
  Keyboard.write(KEY_RETURN);
  if (!waitAbortable(300)) return false;
  return true;
}

// ---------------- Core Job Implementations (Core 1 only) ----------------

void runTempSshJob(uint8_t consoleMode, uint16_t charDelay, bool autoReturnHmi) {
  String pubKey;
  if (xSemaphoreTake(stateMutex, pdMS_TO_TICKS(100)) == pdTRUE) {
    pubKey = cfgPubKey;
    xSemaphoreGive(stateMutex);
  }

  setStatus("步骤 1/4: 切换控制台并登录 root...", 10, true);
  if (!enterRootConsole(consoleMode, charDelay)) {
    setStatus("已中止", 0, false);
    return;
  }

  setStatus("步骤 2/4: 生成校验脚本并写入 /tmp...", 25, true);
  String script = buildTempSshScript(pubKey);
  String shaHex = computeSha256Hex(script);
  String md5Hex = computeMd5Hex(script);
  String b64 = encodeBase64(script);
  if (b64.length() == 0) {
    setStatus("内存编码失败", 0, false);
    return;
  }

  // Wrap Base64 in 60-char lines so tty line buffers never overflow
  String payload;
  payload.reserve(b64.length() + 420);
  payload += "cat >/tmp/p.b64 <<'B64'\n";
  for (size_t i = 0; i < b64.length(); i += 60) {
    size_t chunk = min(static_cast<size_t>(60), b64.length() - i);
    payload += b64.substring(i, i + chunk);
    payload += '\n';
  }
  payload += "B64\n";

  if (!typeStringSlow(payload, charDelay, 25, 76)) {
    setStatus("已中止", 0, false);
    return;
  }

  setStatus("步骤 3/4: 校验完整性并拉起临时 SSH...", 80, true);
  // Fail-closed: if neither sha256sum nor md5sum exists, abort instead of OK=1
  String verifyAndRun =
    "(base64 -d /tmp/p.b64 >/tmp/id4_ssh.sh 2>/dev/null || openssl base64 -d -in /tmp/p.b64 -out /tmp/id4_ssh.sh); "
    "OK=0; "
    "if command -v sha256sum >/dev/null 2>&1; then "
    "set -- $(sha256sum /tmp/id4_ssh.sh); [ \"$1\" = \"" + shaHex + "\" ] && OK=1; "
    "elif command -v md5sum >/dev/null 2>&1; then "
    "set -- $(md5sum /tmp/id4_ssh.sh); [ \"$1\" = \"" + md5Hex + "\" ] && OK=1; "
    "else echo \"===NO_HASH_TOOL_ABORTED===\"; fi; "
    "[ \"$OK\" = \"1\" ] && sh /tmp/id4_ssh.sh || echo \"===HASH_MISMATCH_ABORTED===\"\n";

  if (!typeStringSlow(verifyAndRun, charDelay, 80, 92)) {
    setStatus("已中止", 0, false);
    return;
  }

  if (!waitAbortable(3500)) {
    setStatus("已中止", 0, false);
    return;
  }

  if (autoReturnHmi) {
    setStatus("步骤 4/4: 切回原厂桌面...", 96, true);
    sendShortcut("ctrl_alt_f7");
    if (!waitAbortable(250)) {
      setStatus("已中止", 0, false);
      return;
    }
  }

  setStatus("完成！可连车机热点并用电脑运行 1-connect-ssh.bat", 100, false);
}

void runRescueJob(uint8_t consoleMode, uint16_t charDelay, bool withReboot) {
  setStatus(withReboot ? "正在执行还原备份并重启..." : "抢窗救砖指令发送中...", 30, true);
  if (!enterRootConsole(consoleMode, charDelay)) {
    setStatus("已中止", 0, false);
    return;
  }
  String cmd = buildRescueCommand(withReboot) + "\n";
  if (!typeStringSlow(cmd, charDelay, 40, 95)) {
    setStatus("已中止", 0, false);
    return;
  }
  setStatus(withReboot ? "已发送还原与重启指令" : "抢窗还原指令已发送，等待车机重启", 100, false);
}

// ---------------- Background Worker Task (Core 1) ----------------

void hidWorkerTask(void* pv) {
  uint32_t lastRescueEpoch = 0;
  uint8_t epochAttempts = 0;
  uint32_t epochStartTime = 0;

  while (true) {
    JobType job = JOB_NONE;
    String textCopy, keyCopy;
    bool enterCopy = false, autoRetCopy = true;
    uint8_t modeCopy = DEFAULT_CONSOLE_MODE;
    uint16_t delayCopy = DEFAULT_CHAR_DELAY_MS;

    if (xSemaphoreTake(stateMutex, pdMS_TO_TICKS(50)) == pdTRUE) {
      if (pendingJob != JOB_NONE) {
        job = pendingJob;
        pendingJob = JOB_NONE;
        textCopy = pendingText;
        keyCopy = pendingKeyName;
        enterCopy = pendingEnter;
        autoRetCopy = pendingAutoReturn;
        modeCopy = pendingConsoleMode;
        delayCopy = pendingCharDelay;
      }
      xSemaphoreGive(stateMutex);
    }

    if (job != JOB_NONE) {
      if (abortRequested) {
        Keyboard.releaseAll();
        setStatus("已中止", 0, false);
        continue;
      }
      if (job == JOB_TEMP_SSH) {
        runTempSshJob(modeCopy, delayCopy, autoRetCopy);
      } else if (job == JOB_RETURN_HMI) {
        setStatus("切回原厂桌面...", 50, true);
        sendShortcut(keyCopy);
        if (waitAbortable(150)) {
          setStatus("已发送切回原厂桌面按键", 100, false);
        } else {
          setStatus("已中止", 0, false);
        }
      } else if (job == JOB_REBOOT_CAR) {
        setStatus("正在登录并发送车机重启...", 30, true);
        if (!enterRootConsole(modeCopy, delayCopy) ||
            !typeStringSlow("sync; reboot\n", delayCopy, 50, 95)) {
          setStatus("已中止", 0, false);
        } else {
          setStatus("已发送重启指令（车机将清空 /tmp 并重启）", 100, false);
        }
      } else if (job == JOB_SEND_KEY) {
        setStatus("发送快捷键: " + keyCopy, 50, true);
        sendShortcut(keyCopy);
        setStatus("空闲", 0, false);
      } else if (job == JOB_TYPE_TEXT) {
        setStatus("虚拟键盘输入中...", 20, true);
        String out = textCopy;
        if (enterCopy) out += '\n';
        if (typeStringSlow(out, delayCopy, 20, 95)) {
          setStatus("发送完成", 100, false);
        } else {
          setStatus("已中止", 0, false);
        }
      } else if (job == JOB_RESCUE_ONCE) {
        runRescueJob(modeCopy, delayCopy, true);
      }
      Keyboard.releaseAll();
      continue;
    }

    if (abortRequested) {
      Keyboard.releaseAll();
      if (jobBusy) {
        setStatus("已紧急停止", 0, false);
      }
    }

    // Bounded per-epoch rescue loop (max 2 attempts per USB enumeration at +4s and +10s)
    if (rescueArmed && usbMounted && !abortRequested) {
      uint32_t epochNow = usbMountEpoch;
      if (epochNow != lastRescueEpoch) {
        lastRescueEpoch = epochNow;
        epochAttempts = 0;
        epochStartTime = millis();
      }
      if (epochAttempts < RESCUE_MAX_ATTEMPTS_PER_EPOCH) {
        uint32_t elapsed = millis() - epochStartTime;
        uint32_t targetDelay = (epochAttempts == 0) ? RESCUE_RETRY_DELAY1_MS : RESCUE_RETRY_DELAY2_MS;
        if (elapsed >= targetDelay) {
          epochAttempts++;
          uint8_t m = DEFAULT_CONSOLE_MODE;
          uint16_t d = DEFAULT_CHAR_DELAY_MS;
          if (xSemaphoreTake(stateMutex, pdMS_TO_TICKS(50)) == pdTRUE) {
            m = cfgConsoleMode;
            d = cfgCharDelay;
            xSemaphoreGive(stateMutex);
          }
          runRescueJob(m, d, false);
          Keyboard.releaseAll();
        }
      }
    }

    vTaskDelay(pdMS_TO_TICKS(40));
  }
}

// ---------------- HTTP Handlers (Core 0) ----------------

bool enqueueJobAtomic(JobType type, const String& text, const String& key,
                    bool withEnter, bool autoRet,
                    uint8_t cMode, uint16_t cDelay, const String& initStatus) {
  bool accepted = false;
  if (xSemaphoreTake(stateMutex, pdMS_TO_TICKS(100)) == pdTRUE) {
    if (!jobBusy && pendingJob == JOB_NONE) {
      abortRequested = false;
      jobBusy = true;
      jobProgress = 5;
      stateText = initStatus;
      pendingJob = type;
      pendingText = text;
      pendingKeyName = key;
      pendingEnter = withEnter;
      pendingAutoReturn = autoRet;
      pendingConsoleMode = (cMode <= 2) ? cMode : cfgConsoleMode;
      pendingCharDelay = (cDelay >= 8 && cDelay <= 40) ? cDelay : cfgCharDelay;
      accepted = true;
    }
    xSemaphoreGive(stateMutex);
  }
  return accepted;
}

bool queueJobHttp(JobType type, const String& text = "", const String& key = "",
                  bool withEnter = false, bool autoRet = true,
                  uint8_t cMode = 255, uint16_t cDelay = 0) {
  if (!usbMounted) {
    server.send(409, "application/json", "{\"ok\":false,\"msg\":\"未检测到车机 USB 连接，请确认插在非 CH340 的 OTG 口！\"}");
    return false;
  }
  if (!enqueueJobAtomic(type, text, key, withEnter, autoRet, cMode, cDelay, "准备执行...")) {
    server.send(409, "application/json", "{\"ok\":false,\"msg\":\"当前有任务正在执行，请稍候或点紧急停止\"}");
    return false;
  }
  return true;
}

void handleRoot() {
  server.send_P(200, "text/html; charset=utf-8", INDEX_HTML);
}

void handleNotFound() {
  server.sendHeader("Location", "http://192.168.4.1/", true);
  server.send(302, "text/plain", "");
}

void handleStatus() {
  String sText, pub;
  bool busy = false;
  uint8_t prog = 0;
  uint8_t cMode = DEFAULT_CONSOLE_MODE;
  uint16_t cDelay = DEFAULT_CHAR_DELAY_MS;

  if (xSemaphoreTake(stateMutex, pdMS_TO_TICKS(100)) == pdTRUE) {
    sText = stateText;
    busy = jobBusy;
    prog = jobProgress;
    pub = cfgPubKey;
    cMode = cfgConsoleMode;
    cDelay = cfgCharDelay;
    xSemaphoreGive(stateMutex);
  }

  String json = "{";
  json += "\"usbMounted\":" + String(usbMounted ? "true" : "false") + ",";
  json += "\"busy\":" + String(busy ? "true" : "false") + ",";
  json += "\"stateText\":\"" + jsonEscape(sText) + "\",";
  json += "\"progress\":" + String(prog) + ",";
  json += "\"rescueArmed\":" + String(rescueArmed ? "true" : "false") + ",";
  json += "\"hasPubKey\":" + String(pub.length() > 0 ? "true" : "false") + ",";
  json += "\"pubKey\":\"" + jsonEscape(pub) + "\",";
  json += "\"consoleMode\":" + String(cMode) + ",";
  json += "\"charDelay\":" + String(cDelay) + ",";
  json += "\"apSsid\":\"" + String(DEFAULT_AP_SSID) + "\"";
  json += "}";
  server.send(200, "application/json", json);
}

void handleTempSsh() {
  uint8_t cMode = cfgConsoleMode;
  uint16_t cDelay = cfgCharDelay;
  String pub;
  if (xSemaphoreTake(stateMutex, pdMS_TO_TICKS(100)) == pdTRUE) {
    cMode = cfgConsoleMode;
    cDelay = cfgCharDelay;
    pub = cfgPubKey;
    xSemaphoreGive(stateMutex);
  }
  if (server.hasArg("consoleMode")) cMode = static_cast<uint8_t>(server.arg("consoleMode").toInt());
  if (server.hasArg("charDelay")) cDelay = static_cast<uint16_t>(server.arg("charDelay").toInt());
  if (cMode > 2) cMode = DEFAULT_CONSOLE_MODE;
  if (cDelay < 8 || cDelay > 40) cDelay = DEFAULT_CHAR_DELAY_MS;
  bool autoRet = !server.hasArg("autoReturn") || server.arg("autoReturn") == "1";

  uint16_t etaSec = estimateTempSshSeconds(pub, cDelay);
  if (queueJobHttp(JOB_TEMP_SSH, "", "", false, autoRet, cMode, cDelay)) {
    String resp = "{\"ok\":true,\"etaSec\":" + String(etaSec) +
                  ",\"msg\":\"已开始执行，预计约 " + String(etaSec) + " 秒，请等待进度条走完 100%...\"}";
    server.send(200, "application/json", resp);
  }
}

void handleReturnHmi() {
  String key = server.hasArg("key") ? server.arg("key") : "ctrl_alt_f7";
  if (queueJobHttp(JOB_RETURN_HMI, "", key)) {
    server.send(200, "application/json", "{\"ok\":true,\"msg\":\"正在切回原厂桌面...\"}");
  }
}

void handleRebootCar() {
  uint8_t cMode = server.hasArg("consoleMode") ? static_cast<uint8_t>(server.arg("consoleMode").toInt()) : cfgConsoleMode;
  uint16_t cDelay = server.hasArg("charDelay") ? static_cast<uint16_t>(server.arg("charDelay").toInt()) : cfgCharDelay;
  if (queueJobHttp(JOB_REBOOT_CAR, "", "", false, false, cMode, cDelay)) {
    server.send(200, "application/json", "{\"ok\":true,\"msg\":\"正在发送车机重启指令...\"}");
  }
}

void handleKey() {
  String key = server.hasArg("key") ? server.arg("key") : "";
  if (key.length() == 0) {
    server.send(400, "application/json", "{\"ok\":false,\"msg\":\"缺少按键参数\"}");
    return;
  }
  if (queueJobHttp(JOB_SEND_KEY, "", key)) {
    server.send(200, "application/json", "{\"ok\":true,\"msg\":\"已发送按键\"}");
  }
}

void handleType() {
  String text = server.hasArg("text") ? server.arg("text") : "";
  bool withEnter = server.hasArg("enter") && server.arg("enter") == "1";
  uint16_t cDelay = server.hasArg("charDelay") ? static_cast<uint16_t>(server.arg("charDelay").toInt()) : cfgCharDelay;
  if (text.length() == 0) {
    server.send(400, "application/json", "{\"ok\":false,\"msg\":\"文本为空\"}");
    return;
  }
  if (!isPrintableAsciiText(text, true)) {
    server.send(400, "application/json", "{\"ok\":false,\"msg\":\"仅支持英文、数字和常用符号，不支持中文字符\"}");
    return;
  }
  if (queueJobHttp(JOB_TYPE_TEXT, text, "", withEnter, false, 255, cDelay)) {
    server.send(200, "application/json", "{\"ok\":true,\"msg\":\"正在模拟输入...\"}");
  }
}

void handleRescueOnce() {
  uint8_t cMode = server.hasArg("consoleMode") ? static_cast<uint8_t>(server.arg("consoleMode").toInt()) : cfgConsoleMode;
  uint16_t cDelay = server.hasArg("charDelay") ? static_cast<uint16_t>(server.arg("charDelay").toInt()) : cfgCharDelay;
  if (queueJobHttp(JOB_RESCUE_ONCE, "", "", false, false, cMode, cDelay)) {
    server.send(200, "application/json", "{\"ok\":true,\"msg\":\"已开始还原备份...\"}");
  }
}

void handleRescueArm() {
  bool arm = server.hasArg("arm") && server.arg("arm") == "1";
  rescueArmed = arm;
  if (!arm) {
    abortRequested = true;
    if (xSemaphoreTake(stateMutex, pdMS_TO_TICKS(50)) == pdTRUE) {
      stateText = "抢窗救砖已关闭";
      xSemaphoreGive(stateMutex);
    }
    server.send(200, "application/json", "{\"ok\":true,\"msg\":\"已关闭自动抢窗救砖\"}");
  } else {
    abortRequested = false;
    if (xSemaphoreTake(stateMutex, pdMS_TO_TICKS(50)) == pdTRUE) {
      stateText = "抢窗救砖已武装！等待车机重启枚举 USB";
      xSemaphoreGive(stateMutex);
    }
    server.send(200, "application/json", "{\"ok\":true,\"msg\":\"抢窗救砖已开启\"}");
  }
}

void handleAbort() {
  // Never touch Keyboard or clear jobBusy from Core 0; signal Core 1 to abort cleanly.
  abortRequested = true;
  rescueArmed = false;
  if (xSemaphoreTake(stateMutex, pdMS_TO_TICKS(50)) == pdTRUE) {
    if (pendingJob != JOB_NONE) pendingJob = JOB_NONE;
    stateText = "正在紧急停止...";
    xSemaphoreGive(stateMutex);
  }
  server.send(200, "application/json", "{\"ok\":true,\"msg\":\"已发送紧急停止指令\"}");
}

void handleSettings() {
  String pub = sanitizePubKey(server.hasArg("pubKey") ? server.arg("pubKey") : "");
  String apPass = server.hasArg("apPass") ? server.arg("apPass") : "";
  apPass.trim();

  if (apPass.length() > 0) {
    if (apPass.length() < 8 || apPass.length() > 63 || !isPrintableAsciiText(apPass, false)) {
      server.send(400, "application/json", "{\"ok\":false,\"msg\":\"WiFi 密码需为 8~63 位可打印 ASCII 字符\"}");
      return;
    }
  }

  uint8_t cMode = server.hasArg("consoleMode") ? static_cast<uint8_t>(server.arg("consoleMode").toInt()) : cfgConsoleMode;
  uint16_t cDelay = server.hasArg("charDelay") ? static_cast<uint16_t>(server.arg("charDelay").toInt()) : cfgCharDelay;
  if (cMode > 2) cMode = DEFAULT_CONSOLE_MODE;
  if (cDelay < 8 || cDelay > 40) cDelay = DEFAULT_CHAR_DELAY_MS;

  prefs.begin(NVS_NAMESPACE, false);
  prefs.putString("pubKey", pub);
  prefs.putUChar("cMode", cMode);
  prefs.putUShort("cDelay", cDelay);
  bool needRestart = false;
  if (apPass.length() >= 8) {
    prefs.putString("apPass", apPass);
    needRestart = true;
  }
  prefs.end();

  if (xSemaphoreTake(stateMutex, pdMS_TO_TICKS(100)) == pdTRUE) {
    cfgPubKey = pub;
    cfgConsoleMode = cMode;
    cfgCharDelay = cDelay;
    xSemaphoreGive(stateMutex);
  }

  if (needRestart) {
    server.send(200, "application/json", "{\"ok\":true,\"msg\":\"设置已保存，WiFi 新密码将于 2 秒后重启生效\"}");
    pendingRestartAt = millis() + 1200;
  } else {
    server.send(200, "application/json", "{\"ok\":true,\"msg\":\"设置已保存到 NVS\"}");
  }
}

// ---------------- Setup & Main Loop ----------------

void loadSettings() {
  prefs.begin(NVS_NAMESPACE, true);
  cfgPubKey = sanitizePubKey(prefs.getString("pubKey", ""));
  cfgApPass = prefs.getString("apPass", DEFAULT_AP_PASS);
  cfgConsoleMode = prefs.getUChar("cMode", DEFAULT_CONSOLE_MODE);
  cfgCharDelay = prefs.getUShort("cDelay", DEFAULT_CHAR_DELAY_MS);
  prefs.end();
  if (cfgApPass.length() < 8 || cfgApPass.length() > 63 || !isPrintableAsciiText(cfgApPass, false)) {
    cfgApPass = DEFAULT_AP_PASS;
  }
  if (cfgConsoleMode > 2) cfgConsoleMode = DEFAULT_CONSOLE_MODE;
  if (cfgCharDelay < 8 || cfgCharDelay > 40) cfgCharDelay = DEFAULT_CHAR_DELAY_MS;
}

void updateStatusLed() {
  static uint32_t lastLed = 0;
  uint32_t now = millis();
  if (now - lastLed < 60) return;
  lastLed = now;

  if (rescueArmed) {
    bool on = (now / 150) % 2 == 0;
    setLed(on ? LED_BRIGHTNESS : 0, 0, 0);
  } else if (jobBusy) {
    bool on = (now / 120) % 2 == 0;
    setLed(0, on ? LED_BRIGHTNESS : 2, on ? LED_BRIGHTNESS : 2);
  } else if (usbMounted) {
    setLed(0, LED_BRIGHTNESS / 2, 0);
  } else {
    // Smooth triangle breathing wave (1..10..1)
    uint32_t phase = (now / 80) % 20;
    uint8_t wave = static_cast<uint8_t>(1 + (phase <= 10 ? phase : (20 - phase)));
    setLed(0, 0, wave);
  }
}

void handleBootButton() {
  static bool stableState = HIGH;
  static bool rawPrev = HIGH;
  static uint32_t lastBounceAt = 0;
  static uint32_t pressStart = 0;

  bool rawCur = digitalRead(PIN_BOOT_BTN);
  uint32_t now = millis();

  if (rawCur != rawPrev) {
    lastBounceAt = now;
    rawPrev = rawCur;
  }
  if (now - lastBounceAt < 30) return;

  if (stableState == HIGH && rawCur == LOW) {
    stableState = LOW;
    pressStart = now;
  } else if (stableState == LOW && rawCur == LOW) {
    uint32_t held = now - pressStart;
    if (held >= 10000) {
      // 10s hold: blink yellow 3 times, clear NVS, and restart
      for (int i = 0; i < 3; ++i) {
        setLed(LED_BRIGHTNESS, LED_BRIGHTNESS, 0);
        delay(120);
        setLed(0, 0, 0);
        delay(120);
      }
      prefs.begin(NVS_NAMESPACE, false);
      prefs.clear();
      prefs.end();
      ESP.restart();
    }
  } else if (stableState == LOW && rawCur == HIGH) {
    stableState = HIGH;
    uint32_t held = now - pressStart;
    if (held >= 50 && held < 1500 && (jobBusy || rescueArmed)) {
      abortRequested = true;
      rescueArmed = false;
      if (xSemaphoreTake(stateMutex, pdMS_TO_TICKS(50)) == pdTRUE) {
        if (pendingJob != JOB_NONE) pendingJob = JOB_NONE;
        stateText = "按键触发紧急停止...";
        xSemaphoreGive(stateMutex);
      }
    } else if (held >= 2000 && held < 5000 && usbMounted && !rescueArmed) {
      // Release-triggered 2s hold avoids firing during a 10s NVS reset hold
      enqueueJobAtomic(JOB_TEMP_SSH, "", "", false, true, 255, 0, "BOOT 按键触发临时 SSH...");
    }
  }
}

void setup() {
  Serial.begin(115200);
  pinMode(PIN_BOOT_BTN, INPUT_PULLUP);
  setLed(0, 0, LED_BRIGHTNESS / 2);

  stateMutex = xSemaphoreCreateMutex();
  loadSettings();

  // Initialize native USB HID Keyboard (GPIO19/20 OTG port)
  USB.onEvent(usbEventCallback);
  USB.productName("ID4 S3 HID Tool");
  USB.manufacturerName("ESP32-S3");
  Keyboard.begin();
  USB.begin();

  // Start local WPA2 WiFi AP first, then apply TX power cap
  WiFi.mode(WIFI_AP);
  WiFi.softAP(DEFAULT_AP_SSID, cfgApPass.c_str());
  WiFi.setTxPower(WIFI_TX_POWER);

  // Captive portal DNS redirect to 192.168.4.1
  dnsServer.start(53, "*", WiFi.softAPIP());

  server.on("/", HTTP_GET, handleRoot);
  server.on("/api/status", HTTP_GET, handleStatus);
  server.on("/api/temp-ssh", HTTP_POST, handleTempSsh);
  server.on("/api/return-hmi", HTTP_POST, handleReturnHmi);
  server.on("/api/reboot-car", HTTP_POST, handleRebootCar);
  server.on("/api/key", HTTP_POST, handleKey);
  server.on("/api/type", HTTP_POST, handleType);
  server.on("/api/rescue-once", HTTP_POST, handleRescueOnce);
  server.on("/api/rescue-arm", HTTP_POST, handleRescueArm);
  server.on("/api/abort", HTTP_POST, handleAbort);
  server.on("/api/settings", HTTP_POST, handleSettings);
  server.onNotFound(handleNotFound);
  server.begin();

  xTaskCreatePinnedToCore(hidWorkerTask, "hidWorker", 8192, nullptr, 1, nullptr, 1);
  Serial.println("ID4-S3-Tool booted. AP IP: " + WiFi.softAPIP().toString());
}

void loop() {
  static bool prevMounted = false;
#if HAS_TUD_MOUNTED
  bool mountedNow = tud_mounted() && !tud_suspended();
#else
  bool mountedNow = usbEventMounted;
#endif
  usbMounted = mountedNow;
  if (!prevMounted && mountedNow) {
    usbMountEpoch++;
  }
  prevMounted = mountedNow;

  if (pendingRestartAt != 0 && static_cast<int32_t>(millis() - pendingRestartAt) >= 0) {
    pendingRestartAt = 0;
    ESP.restart();
  }

  dnsServer.processNextRequest();
  server.handleClient();
  handleBootButton();
  updateStatusLed();
  delay(2);
}
