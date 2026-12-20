#pragma once

#include <Arduino.h>

// Sanitizes an SSH public key to a single clean ASCII line without CR/LF.
inline String sanitizePubKey(const String& raw) {
  String out;
  out.reserve(raw.length());
  for (size_t i = 0; i < raw.length(); ++i) {
    char c = raw[i];
    if (c == '\r' || c == '\n') continue;
    if (c >= 32 && c <= 126) out += c;
  }
  out.trim();
  return out;
}

// Builds a compact, pure-ASCII, LF-only POSIX sh script that starts a temporary
// OpenSSH daemon strictly inside /tmp/id4_ssh (RAM disk). Never modifies /lge or /data.
inline String buildTempSshScript(const String& rawPubKey) {
  String pubKey = sanitizePubKey(rawPubKey);
  String s;
  s.reserve(1800);

  s += "#!/bin/sh\n";
  s += "D=/tmp/id4_ssh\n";
  s += "C=$D/sshd.cfg\n";
  s += "mkdir -p \"$D\" /var/empty /run/sshd 2>/dev/null || true\n";
  s += "[ -f \"$D/pid\" ] && kill \"$(cat \"$D/pid\" 2>/dev/null)\" 2>/dev/null || true\n";
  s += "sleep 1\n";
  s += "S=$(command -v sshd 2>/dev/null || true)\n";
  s += "[ -x \"$S\" ] || [ ! -x /usr/sbin/sshd ] || S=/usr/sbin/sshd\n";
  s += "[ -x \"$S\" ] || [ ! -x /sbin/sshd ] || S=/sbin/sshd\n";
  s += "K=$(command -v ssh-keygen 2>/dev/null || true)\n";
  s += "[ -x \"$K\" ] || [ ! -x /usr/bin/ssh-keygen ] || K=/usr/bin/ssh-keygen\n";
  s += "[ -x \"$K\" ] || [ ! -x /usr/sbin/ssh-keygen ] || K=/usr/sbin/ssh-keygen\n";
  s += "[ -x \"$S\" ] || { echo \"===ERR_NO_SSHD===\"; exit 1; }\n";
  s += "if [ ! -f \"$D/hk\" ]; then\n";
  s += "  if [ -x \"$K\" ]; then \"$K\" -t ed25519 -f \"$D/hk\" -N \"\" >/dev/null 2>&1 || \"$K\" -t rsa -b 2048 -f \"$D/hk\" -N \"\" >/dev/null 2>&1\n";
  s += "  else for k in /etc/ssh/ssh_host_ed25519_key /etc/ssh/ssh_host_rsa_key; do [ -f \"$k\" ] && cp \"$k\" \"$D/hk\" && break; done; fi\n";
  s += "fi\n";
  s += "chmod 600 \"$D/hk\" 2>/dev/null || true\n";
  s += "PORT=22\n";
  s += "if (netstat -lnt 2>/dev/null || ss -lnt 2>/dev/null) | grep -qE '(:22 |\\.22 )'; then PORT=2222; fi\n";
  s += "echo \"Port $PORT\" >\"$C\"\n";
  s += "cat >>\"$C\" <<'__CFG__'\n";
  s += "HostKey /tmp/id4_ssh/hk\nPidFile /tmp/id4_ssh/pid\nStrictModes no\nSubsystem sftp internal-sftp\n";
  if (pubKey.length() == 0) {
    s += "PermitRootLogin yes\nPasswordAuthentication yes\nPermitEmptyPasswords yes\n__CFG__\n";
  } else {
    s += "PermitRootLogin prohibit-password\nPubkeyAuthentication yes\nAuthorizedKeysFile /tmp/id4_ssh/ak\nPasswordAuthentication no\nPermitEmptyPasswords no\n__CFG__\n";
    s += "cat >\"$D/ak\" <<'__AK__'\n" + pubKey + "\n__AK__\nchmod 600 \"$D/ak\"\n";
  }
  s += "echo \"UsePAM no\" >>\"$C\"\n";
  s += "if \"$S\" -t -f \"$C\" 2>&1 | grep -qi usepam; then sed -i '/UsePAM/d' \"$C\"; fi\n";
  s += "N=$(ip -4 route 2>/dev/null | grep -oE '10\\.173\\.[0-9]+\\.0/24' | head -n 1); N=${N:-10.173.189.0/24}\n";
  s += "IP=$(command -v iptables 2>/dev/null || true)\n";
  s += "[ -x \"$IP\" ] || [ ! -x /usr/sbin/iptables ] || IP=/usr/sbin/iptables\n";
  s += "[ -x \"$IP\" ] || [ ! -x /sbin/iptables ] || IP=/sbin/iptables\n";
  s += "[ -x \"$IP\" ] && { \"$IP\" -C INPUT -s \"$N\" -p tcp --dport \"$PORT\" -j ACCEPT 2>/dev/null || \"$IP\" -I INPUT 1 -s \"$N\" -p tcp --dport \"$PORT\" -j ACCEPT; }\n";
  s += "\"$S\" -D -e -f \"$C\" </dev/null >\"$D/log\" 2>&1 &\n";
  s += "sleep 1\n";
  s += "P=$(cat \"$D/pid\" 2>/dev/null || true)\n";
  s += "if { [ -z \"$P\" ] || ! kill -0 \"$P\" 2>/dev/null; } && [ \"$PORT\" = \"22\" ]; then\n";
  s += "  PORT=2222\n";
  s += "  sed -i 's/^Port 22$/Port 2222/' \"$C\"\n";
  s += "  [ -x \"$IP\" ] && { \"$IP\" -C INPUT -s \"$N\" -p tcp --dport 2222 -j ACCEPT 2>/dev/null || \"$IP\" -I INPUT 1 -s \"$N\" -p tcp --dport 2222 -j ACCEPT; }\n";
  s += "  \"$S\" -D -e -f \"$C\" </dev/null >\"$D/log\" 2>&1 &\n";
  s += "  sleep 1\n";
  s += "  P=$(cat \"$D/pid\" 2>/dev/null || true)\n";
  s += "fi\n";
  s += "if [ -n \"$P\" ] && kill -0 \"$P\" 2>/dev/null; then echo \"$PORT\" >\"$D/port\"; echo \"===ID4_SSH_READY:$PORT===\"; else echo \"===ID4_SSH_FAILED===\"; cat \"$D/log\" 2>/dev/null || true; fi\n";
  return s;
}

// Builds an idempotent rescue command to restore factory wlan_startup.sh
// from known car-local backup paths (for future persistence recovery).
inline String buildRescueCommand(bool withReboot) {
  String cmd =
    "for f in /data/lge/wlan_startup.sh.orig /data/lge/wlan_startup.sh.bak /data/lge/ssh/wlan.installbak; do "
    "[ -f \"$f\" ] && cp -a \"$f\" /lge/app_rw/wlan/wlan_startup.sh && break; "
    "done; "
    "chmod 755 /lge/app_rw/wlan/wlan_startup.sh 2>/dev/null || true; "
    "chmod -x /data/lge/wlan/hook.sh 2>/dev/null || true; "
    "sync";
  if (withReboot) {
    cmd += "; reboot";
  }
  return cmd;
}
