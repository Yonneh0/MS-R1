# MS-R1 Vendor Surface & Security Audit

- **Date:** 2026-12-22 (board clock, CST) / audit run 2026-12-21T23:xx America/New_York
- **Target:** host alias `r1` — Minisforum MS-R1 (CIX CP8180 "Sky1"), aarch64, Debian 12 bookworm
- **Kernel:** `Linux r1 6.6.10-cix-build-generic #2 SMP PREEMPT Wed Apr 29 11:54:26 CST 2026 aarch64`
- **Method:** read-only SSH (`control-mcp-ssh` exec, ≤4.9 s/call) + offline GitHub reads of the vendor build repos. **No state on the board was modified.** Every remediation below is a *recommendation* with the exact reversible command; nothing was executed.
- **Secrets policy:** no password hashes, key bodies, or tokens are reproduced. Empty-hash facts, hash *algorithm* ids, file sizes, and URL/endpoint strings only.

---

## 0. Network context (bind surface)

```
ip -br addr
lo         127.0.0.1/8 ::1/128
enP2p1s0   UP   10.255.0.2/24  fe80::4c5a:9979...   (wired)
enP3p49s0  DOWN
eth0       DOWN
wlp97s0    UP   192.168.1.124/24  2600:6c4a:...      (wifi, default route via 192.168.1.1)
```
Two live networks: wired `10.255.0.0/24` and wifi `192.168.1.0/24`. Every listener below binds `*`/`0.0.0.0`, i.e. **exposed on both**.

Failed units at boot (`systemctl --failed`): `networking.service`, `ifupdown-wait-online.service`, `nftables.service` — corroborates "no working firewall" (see F-04).

---

## 1. EXPOSURE

### 1.1 Listening sockets (`ss -tulpan`, `ss -tlnp`)
| Proto | Local addr | Owner (pid) | Binary / unit |
|---|---|---|---|
| tcp | `*:22` | sshd (3659) + systemd (1) | `/usr/sbin/sshd`, `ssh.service` + `ssh.socket` |
| tcp | `*:5201` | iperf3 (749) | `/usr/bin/iperf3`, `iperf3.service` (`User=iperf3`) |
| udp | `0.0.0.0:5353`, `*:5353` | avahi-daemon (653) | `/usr/sbin/avahi-daemon`, `avahi-daemon.socket` |
| udp | `*:50164`, `*:51636` | avahi-daemon (653) | (mDNS ephemeral) |
| udp | `[fe80::...]:546` | NetworkManager (682) | DHCPv6 client |

**Not listening:** rpcbind `:111`, vsftpd `:21`, telnet, anything else. (`ss -a | grep -E ':111 |:2049 '` → empty.)

### 1.2 sshd effective config (`sshd -T`)
```
port 22 / listenaddress 0.0.0.0:22 / listenaddress [::]:22
permitrootlogin without-password
passwordauthentication yes        <-- enabled
pubkeyauthentication yes
kbdinteractiveauthentication no
x11forwarding no
allowtcpforwarding yes / allowagentforwarding yes
maxauthtries 6 / usedns no
```
Drop-in `/etc/ssh/sshd_config.d/90-hardening.conf` sets only `PermitRootLogin prohibit-password` + `X11Forwarding no`. **It does not disable password auth**, so `PasswordAuthentication yes` remains in force. `ssh.socket` and `ssh.service` are both `enabled` (socket activation).

### 1.3 PAM / auth quirks
`/etc/pam.d/common-auth`:
```
auth [success=1 default=ignore] pam_unix.so nullok
auth requisite               pam_deny.so
auth required                pam_permit.so
```
`nullok` is present — empty-password accounts are accepted (none exist today, but the policy permits them). `/etc/pam.d/sshd` includes `common-auth`. No `nullok_secure`, no custom backdoor modules.

### 1.4 Accounts, shells, password hashes
- Login shells (`/etc/passwd`, field 7 not nologin/false): **root** (uid 0, `/bin/bash`), **yonneh** (uid 1000, `/bin/bash`, member of `sudo`). `llama` is a locked, restricted service account. No `cix` user exists (the vendor desktop script would create one — absent here; see §4).
- `/etc/shadow` facts (**no hash values reproduced**):
  - **Empty hashes: none.** (`awk -F: 'length($2)==0'` → empty.)
  - Locked (`!`/`*` prefix): all stock system accounts incl. `daemon, bin, sys, sync, games, man, lp, mail, news, uucp, proxy, www-data, backup, list, irc, _apt, nobody, systemd-network, systemd-timesync, messagebus, dnsmasq, polkitd, iperf3, avahi, lightdm, colord, Debian-gdm, _rpc, dhcpcd, ftp, statd, sshd, pulse, llama`.
  - `root` = `*` (locked, field length 1). `yonneh` = yescrypt (`$y$`, length 73). `llama` = `!` (locked).
  - Net: **no weak/empty credential on the live box**; root is locally locked (but see F-01 tty1 autologin, which bypasses this).

### 1.5 sudoers
`/etc/sudoers`: stock (`root ALL=(ALL:ALL) ALL`, `%sudo ALL=(ALL:ALL) ALL`, `@includedir /etc/sudoers.d`, `secure_path`, `use_pty`). `/etc/sudoers.d/` contains **only `README`**. No `NOPASSWD`, no vendor sudoers fragment. `yonneh` ∈ `sudo` → full root via password.

### 1.6 setuid/setgid binaries not owned by a package
17 setuid binaries in `/usr/bin`,`/usr/sbin` (`chsh newgrp gpasswd su ntfs-3g mount umount sudo expiry chage pkexec ssh-agent passwd chfn mount.nfs mount.cifs unix_chkpwd`) plus `/opt/cixbot/chrome-sandbox` (setuid root).

**All resolve to installed packages.** Important nuance discovered: `dpkg -S /usr/bin/<x>` is **unreliable on this image** because dpkg's file lists store `/bin/...` paths while the live root is usrmerged (`/bin -> usr/bin`). Querying the `/bin` form resolves them:
```
dpkg -S /bin/su /bin/mount /bin/umount /bin/ntfs-3g /bin/ping
util-linux: /bin/su   mount: /bin/mount   mount: /bin/umount
ntfs-3g: /bin/ntfs-3g iputils-ping: /bin/ping
```
`passwd/sudo/pkexec/chsh/newgrp/gpasswd/chfn/expiry/chage/ssh-agent` → `passwd`/`sudo`/`pkexec`/`login`/`openssh-client` packages; `chrome-sandbox` → `cixbot` package. **No orphan/unowned setuid binaries.** (The initial "no path found" for su/mount/umount was a path-prefix artifact, not a finding.)

### 1.7 File capabilities
`getcap -r /usr /opt /usr/local /bin /sbin` → **no output** (no file capabilities set anywhere).

### 1.8 World-writable files outside /tmp,/var
`find /etc /usr /opt /home /root /srv /boot -xdev -type f -perm -0002` → **none**.
(Note: vendor `/etc/rc.local` does `chmod 0666` on *sysfs* remoteproc nodes at runtime — see F-07; that is not a static file.)

### 1.9 Cron & systemd timers
- Root crontab: empty. `/etc/cron.d/`: only stock `e2scrub_all`. `/etc/crontab`: stock run-parts. `cron.daily`: `apt-compat aptitude dpkg logrotate man-db` (stock). `cron.weekly`: `man-db`. `cron.hourly`: empty. **No vendor cron.**
- Timers (`systemctl list-timers --all`): `apt-daily`, `apt-daily-upgrade`, `dpkg-db-backup`, `logrotate`, `man-db`, `e2scrub_all`, `fstrim`, `systemd-tmpfiles-clean` — **all stock. No vendor timers.**

### 1.10 Lingering sessions
`/var/lib/systemd/linger/` empty; `loginctl list-users` → `root`, `Debian-gdm`, `yonneh`, all `LINGER=no`. **No lingering.**

---

## 2. VENDOR AUTOSTART / TELEMETRY SURFACE

### 2.1 Vendor executables (ELF / scripts outside stock Debian, ownership checked)
| Path | Size / type | dpkg owner | Notes |
|---|---|---|---|
| `/opt/cixbot/cixbot` | 170,109,248 B ELF (Electron/Chromium) | **`cixbot`** pkg | Exposed as `/usr/bin/cixbot` via `update-alternatives` (auto → /opt/cixbot/cixbot). **Not running.** |
| `/opt/cixbot/resources/app.asar` | 178,505,918 B | `cixbot` pkg | App payload; see endpoints §2.3 |
| `/opt/cixbot/chrome-sandbox` | 57,056 B, **setuid root** | `cixbot` pkg | Chromium sandbox helper |
| `/opt/cixbot/chrome_crashpad_handler` | 1,214,544 B | `cixbot` pkg | Crashpad |
| `/usr/bin/cix-gpt` | 2,175,280 B ELF (May 2025) | **none found** | Python-based tool (references get-pip.py); no systemd unit |
| `/usr/bin/cix-tool` | 2,432,416 B ELF (Apr 2026) | **`cix-common-misc`** | **Contains hard-coded `http://172.16.64.11/cix`**; no systemd unit |
| `/usr/bin/bluetooth-autoconnect` | — | `cix-debian-misc` | Used by bluetooth-autoconnect.service |
| `/usr/bin/load_super_image.sh` | 827 B | `cix-debian-misc` | Mounts Android system_*.img, imports into Docker (vendor flash/dev tool shipped on device) |
| `/usr/bin/cix_resume.sh`, `/usr/bin/cix_audio_codec.sh` | — | vendor | Run by cix_resume.service / rc.local |
| `/usr/share/cix/bin/*` | large blob (clang, aipu_unit_test, cix_test, bw_mem, camera configs, DDR0.IMG, *.tun, *.cal) | vendor | Pushed onto PATH + LD_LIBRARY_PATH (see §2.2) |
| `/usr/local/bin/{backend-test-tools,check-model,check-node,coloredlogs,f2py,humanfriendly,isympy}` | python entry points | **none (pip-installed)** | ONNX/Python tooling |
| `/usr/local/bin/r1-performance.sh` | — | none (operator) | Backs r1-performance.service |
| `/opt/{cix,cix-bkup,audio-chat-gradio,chatbot-gradio,image-multichat-*,rag-chat-*,ltp,cixgpu-*}` | demo/test trees | various `cix-*` pkgs | See §2.4 |

### 2.2 How vendor code starts
- **systemd (enabled):**
  - `cix_resume.service` (WantedBy=sysinit) → `/usr/bin/cix_resume.sh` (parses `resume=` cmdline, swapon/mount for hibernate resume — functional, benign).
  - `cix_resume_prepare.service` (sysinit) → remount rootfs rw if no swsuspend.
  - `cix-audio-switch.service` (multi-user) → **`ExecStart=` is empty → no-op/broken unit** (enabled but does nothing).
  - `bluetooth-autoconnect.service` (WantedBy=bluetooth.service) → `/usr/bin/bluetooth-autoconnect -d`. `bluetooth` itself is **disabled** (operator), so inert.
  - `load-modules.service` (sysinit) → `/usr/bin/load-modules.sh` → `insmod` of **7 out-of-tree vendor modules** (see §3).
  - `S30tee-supplicant.service` → `/usr/sbin/tee-supplicant` (OP-TEE user-space supplicant; TrustZone security component).
  - `r1-performance.service` (/etc/systemd/system) → operator perf script.
  - `cix-check-display.service` **disabled** (operator); `cix-network-recovery.service` **masked**.
- **`/etc/profile.d/cix-conf.sh`:** `export GST_PLUGIN_PATH_1_0=/usr/share/cix/lib/gstreamer-1.0:...`, `export LD_LIBRARY_PATH=/usr/share/cix/lib`, `export PATH=/usr/share/cix/bin:$PATH:/sbin`.
- **`/root/.bashrc:109`:** `export PATH=/usr/share/cix/bin:$PATH`.
- **`/etc/rc.local` (vendor, executable):** modprobes amdgpu stack if AMD VGA; **`chmod 0666 /sys/class/remoteproc/remoteproc*/name` and `.../state`** (F-07); runs `/usr/bin/cix_audio_codec.sh` (copies ALSA UCM2 config by HDA presence); `timedatectl set-local-rtc 1`.
- **Desktop autostart:** `/etc/xdg/autostart/` holds only standard GNOME entries (at-spi, gnome-keyring…); **no vendor .desktop**. `/home/*/.config/autostart` and `/root/.config/autostart` absent.
- **NetworkManager dispatcher.d:** only stock `01-ifupdown`. **udev rules.d:** empty. **cron:** none vendor (§1.9).

### 2.3 Display manager / autologin
- **GDM3 is the active DM** (`display-manager.service` → `gdm.service`; `gdm3` active, `lightdm` disabled/inactive).
- `/etc/gdm3/daemon.conf`: `AutomaticLoginEnable = false`, `AutomaticLogin = mini` — **user `mini` does not exist** (`grep '^mini:' /etc/passwd` → 0). Vendor leftover, inert.
- **`/etc/lightdm/lightdm.conf` lines 126–127: `autologin-user=root`, `autologin-user-timeout=0` (uncommented).** LightDM is disabled now, so this is a **latent root-autologin** config (F-02), written by the vendor `postinstall_desktop*.sh` (which also comments out the PAM root check in `lightdm-autologin`).

### 2.4 cixbot characterisation
- Electron/Chromium desktop app: 170 MB `cixbot` ELF + 178 MB `app.asar` + `chrome-sandbox` (setuid root) + Crashpad + ICU/Vulkan libs. Owned by dpkg package **`cixbot`** (correcting the brief's premise that it is "not dpkg-owned" — it *is* packaged; only `cix-gpt` lacks an owner).
- **Not running:** no `cixbot` process, no listener, and `ss -tnp state established` shows only the two inbound SSH sessions — **no outbound/telemetry connections observed.**
- **Endpoints in `app.asar`:** `https://api.openai.com/v1/chat/completions`, `https://api.openai.com/v1/models`, `http://localhost:9000/api`, plus `example.com`/`nodejs.org`/`expressjs.com` placeholders and doc URLs. → It is an **LLM chatbot client that can call the OpenAI API** (expects an API key, presumably user-supplied at runtime).
- **Credential scan:** a prefix scan (`sk-`, `AKIA`, `ghp_`, `BEGIN…PRIVATE`) of `app.asar` returned **17 matching lines — UNVERIFIED, almost certainly minified-JS false positives; no key value was extracted and none is reported here.** Manual review of `app.asar` is warranted before trusting/running it.
- **Runs as root** if launched (no `User=` anywhere; launched via the `/usr/bin/cixbot` alternatives symlink).
- **The hard-coded `http://172.16.64.11/cix` is NOT in cixbot.** Searched `cixbot` ELF, `app.asar`, and all of `/opt`: no `172.16.64.11`. The only `172.16.x` strings under `/opt` are in `/opt/ltp` test fixtures (a Xiaomi-PDU plugin tarball `172.16.96.x/97.x`, and a Brom/QSPI FPGA `conf.yml` `172.16.16.201`). **The endpoint actually lives in `/usr/bin/cix-tool`** (see §2.5).

### 2.5 cix-gpt / cix-tool / gradio apps
- **`/usr/bin/cix-tool`** (pkg `cix-common-misc`): strings include **`http://172.16.64.11/cix`**, `http://libusb.info`, `https://bootstrap.pypa.io/get-pip.py`, `https://dnschecker.org/`, `https://jira.cixtech.com/browse/DPTSW-`. → vendor tool that talks to a LAN endpoint `172.16.64.11/cix` and uses libusb. No systemd unit (manual CLI).
- **`/usr/bin/cix-gpt`** (**no dpkg owner**): strings include `https://bootstrap.pypa.io/get-pip.py`, `https://dnschecker.org/`, `https://jira.cixtech.com/browse/DPTSW-`, `http://www.debian.org/Bugs/`, `https://gcc.gnu.org/bugs/`. Python-based (PyInstaller-style). No systemd unit.
- **`/opt/audio-chat-gradio`**: `audio-chat-gradio.py` + Whisper `ggml-small-q4_0.bin` + Kokoro TTS `kokoro-v0_19.onnx` + `voices/`. Only external URL in source: `https://en.wiktionary.org/wiki/kokoro` (a doc link). Local speech-to-speech demo; no phone-home.
- **`/opt/chatbot-gradio`**: `README.md` + `chatbot_gradio.py`; no hardcoded external endpoints surfaced.
- Both gradio apps are packaged (`audio-chat-gradio`, `chatbot-gradio` dpkg pkgs), **not running**, low risk.

**Phones home / embedded creds / runs as root (summary):** No active beaconing observed. Vendor-referenced externals: `jira.cixtech.com` (issue tracker), `dnschecker.org`, `bootstrap.pypa.io`, `api.openai.com` (app layer), `172.16.64.11` (cix-tool, LAN). No confirmed embedded secret. cixbot / cix-gpt / cix-tool all execute as **root** when invoked (no dedicated user, no sandboxing unit).

---

## 3. KERNEL / BOOT PERSISTENCE

### 3.1 Kernel cmdline (`/proc/cmdline`)
```
BOOT_IMAGE=/Image console=tty0 console=ttyAMA2,115200 efi=noruntime earlycon=pl011,0x040d0000
arm-smmu-v3.disable_bypass=0 acpi=off splash loglevel=4
root=PARTUUID=9b09cd6c-f03a-44f3-8b56-a9ef965e825f rootwait rw
```
No `init=/bin/sh`, no debug backdoor. (Repo grub default also carries `nosmp usbcore.autosuspend=-1`; live cmdline omits `nosmp`.) Serial console `ttyAMA2,115200` is present → physical serial access is a real attack path (relevant to F-01).

### 3.2 Out-of-tree modules (`lsmod` → `modinfo -n`, flagged if not under `/lib/modules/*/kernel/`)
**7 vendor modules**, all loaded from `/lib/modules/6.6.10-cix-build-generic/extra/` by `/usr/bin/load-modules.sh` (via `load-modules.service`, sysinit):
`amvx`, `aipu`, `rtl_wlan`, `rtl_btusb`, `mali_kbase`, `memory_group_manager`, `protected_memory_allocator`.
`modinfo -n` returned empty for these (they are `insmod`-ed by absolute path, not via depmod). Standard in-tree also loaded: `btusb`, `mt7921e`, `mac80211`, `cfg80211`, `snd_soc_sky1_sound_card`, `snd_soc_rt5682s`, `cix_dsp_rproc`, `arm_dma350`, `r8127`, `macb`, etc. → **ring-0 vendor code; see F-05 (unsigned, no lockdown).**

### 3.3 Module load config & blacklists
- `/etc/modules-load.d/`: only `modules.conf -> ../modules`; `/etc/modules` has **no entries**. No vendor modules-load.d.
- `/etc/modprobe.d/blacklist.conf` (vendor) blacklists: `amvx cuse fuse blocklayoutdriver overlay btrfs aes-neon-blk sha512-arm64 aes-neon-bs …` (trims filesystems/drivers). `dkms.conf` present. (Note: `amvx` is blacklisted for modprobe yet explicitly `insmod`-ed by load-modules.sh.)

### 3.4 /dev/mem, lockdown, debug filesystems
- `/dev/mem`: present, `crw-r----- root:kmem` (0640). `/dev/kmem`: **absent**. `/dev/kmsg`: `crw-r--r-- root:root` (**world-readable**). `kmem` group has no members.
- **Kernel lockdown: ABSENT** — `/sys/kernel/security/lockdown` does not exist; `CONFIG_SECURITY_LOCKDOWN_LSM is not set`.
- **Module signing: OFF** — `CONFIG_MODULE_SIG is not set` (unsigned modules loadable; the 7 vendor OOT modules are unsigned).
- `CONFIG_STRICT_DEVMEM=y` (good — restricts /dev/mem kernel-memory access).
- Mounted: `debugfs /sys/kernel/debug (rw)`, `configfs /sys/kernel/config (rw)`, `pstore /sys/fs/pstore`, `securityfs /sys/kernel/security`.
- `mokutil` not installed → Secure Boot state not verifiable from the board.

### 3.5 pstore / ramoops vendor crash dumps
`systemd-pstore.service` **enabled**. `/var/lib/systemd/pstore/` holds:
`console-ramoops-0` (13,240 B), `dmesg-ramoops-0` (192,198 B), `dmesg.txt` (198,790 B).
Keyword scan (`password|token|secret|api.key|BEGIN…PRIVATE`, counts only — no content reproduced):
- `console-ramoops-0`: **0** hits.
- `dmesg-ramoops-0`: 1× `Password`, 1× `password`.
- `dmesg.txt`: 1× `Password`, 1× `password`.
No private keys / tokens / api-keys detected. The single "password" hits are consistent with a kernel/PAM/driver log line, not a credential (context deliberately not extracted). These dumps **persist across reboot** → see F-08.

---

## 4. VENDOR IMAGE BUILD AUDIT (offline, GitHub)

**Repos/branch:** `cixtech/linux_repo__cix_debian12` @ `cix_p1_k6.6_master` (confirmed in `reference/cix-repo-inventory.tsv`); cross-referenced `cixtech/linux_repo__cix_build_scripts` @ same branch. Raw files fetched from `raw.githubusercontent.com`. *This section is the source of truth for what the vendor bakes in by default.*

### 4.1 `script/postinstall.sh` (entry point)
Runs `dpkg -i /cix-debian12.deb` (meta-package), then `apt-get clean; rm -f /cix-debian12.deb /postinstall.sh`. All real configuration lives in the `postinstall_*` scripts + the `.deb` payloads below.

### 4.2 `script/postinstall_base.sh` — core defaults
- `sed -i -e "s/root:x:0:0/root::0:0/g" /etc/passwd` → **empties root's password field at build time** (passwordless root). *Live board: root is locked (`*`) → remediated vs this default.*
- Writes `/etc/systemd/system/getty@tty1.service.d/override.conf`:
  `ExecStart=-/sbin/agetty --autologin root --noclear %I 38400 linux` → **root autologin on tty1**. *Live board: this override IS present and `getty@tty1` is enabled → F-01.*
- Appends to `/root/.bashrc` and `/home/cix/.bashrc`: `PATH` += `/usr/share/cix/bin`, `LD_LIBRARY_PATH=/usr/share/cix/lib`, `GST_PLUGIN_PATH_1_0`, `GST_PLUGIN_SCANNER`. *Live: `/root/.bashrc` carries the PATH line; no `cix` user/home here.*
- `/etc/resolv.conf`: inserts `nameserver 114.114.114.114` and `nameserver 8.8.8.8` (Chinese public resolver + Google). *Live: NetworkManager-managed, uses LAN DNS `192.168.1.1` → diverges.*
- `/etc/default/cpufrequtils` → `GOVERNOR="performance"`.
- `systemctl enable NetworkManager`. Installs `net-tools network-manager iputils-ping vim python3 systemd-timesyncd`.
- **Commented-out (not executed) block** that would create `/etc/ssh/sshd_config.d/cix.conf` with `PermitRootLogin yes` + `PasswordAuthentication yes`, and `#echo "root:root" | chpasswd` — evidence the vendor *considered* enabling root+password SSH; **not active in this script.**

### 4.3 `script/postinstall_desktop_gnome.sh`
- `echo "deb http://mirrors.ustc.edu.cn/debian bookworm main contrib non-free" > /etc/apt/sources.list` → **HTTP apt mirror (USTC, China), overwrites sources.list**. *Live: uses `deb.debian.org`/`security.debian.org` (HTTP, GPG-signed) + NVIDIA HTTPS → diverges from USTC.*
- `useradd -m -G sudo cix; echo "cix:cix" | chpasswd` → **default sudo user `cix` with password `cix`**. *Live: no `cix` user exists.*
- GDM autologin: `replace_line_if_exist "AutomaticLoginEnable =" "AutomaticLoginEnable = true"` + `AutomaticLogin = cix` in `/etc/gdm3/daemon.conf`. *Live: GDM autologin disabled.*
- Installs `task-gnome-desktop sudo openssh-server`, **"Sky1 bringup" `vsftpd`**, **`iperf3`**, `bonnie++`, `cifs-utils`, `pulseaudio`, etc. → explains why `vsftpd` and `iperf3` are present on the live board (vendor-default installs).

### 4.4 `script/postinstall_desktop.sh` and `script/postinstall_desktop_xfce.sh`
- **LightDM root autologin:** appends `autologin-user=root` to `/etc/lightdm/lightdm.conf` + `/usr/share/lightdm/lightdm.conf.d/01_debian.conf`, sets `autologin-user-timeout=0`, and comments out the PAM root guard: `# auth required pam_succeed_if.so user != root quiet_success` in `/etc/pam.d/lightdm-autologin`. → **root autologin via LightDM with the PAM root-check disabled.**
- `systemctl enable getty@tty1.service`. Installs `xfce4`/`lightdm`, `vsftpd`, `iperf3`.
- *Live: `lightdm.conf` does contain `autologin-user=root` + `timeout=0` (vendor wrote it), but LightDM is disabled; GDM3 is the active DM with autologin off → F-02 (latent).*

### 4.5 `script/postinstall_gnome_base.sh`
USTC HTTP mirror; installs `task-gnome-desktop xfce4 lightdm iperf3 xfwm4 gdm3 gnome-common`.

### 4.6 `script/postinstall_console.sh`
Installs `vim`, Vulkan/Wayland/DRM/JPEG/PNG dev libs, `psmisc i2c-tools v4l-utils mtd-utils usbutils pciutils memtool libasound2 alsa-utils dhcpcd`. **No user creation, no autologin, no ssh changes.**

### 4.7 `script/postinstall_compile.sh`
Appends USTC `deb-src` mirror; installs build toolchain (`meson cmake gcc llvm …`); `apt build-dep -y chromium` / `mutter`. (Matches the Chromium/Electron stack seen in cixbot.)

### 4.8 `os/source_deb/cix-grubcfg/etc/default/grub.d/cix_grub.cfg`
`GRUB_TIMEOUT=5`; `GRUB_CMDLINE_LINUX="console=ttyAMA2,115200 efi=noruntime splash earlycon=pl011,0x040d0000 arm-smmu-v3.disable_bypass=0 usbcore.autosuspend=-1 nosmp acpi=off"`. **No GRUB password** → a physical user can edit the kernel cmdline at boot (single-user/root). Compounds F-01.

### 4.9 `os/source_deb/cix-debian-misc/usr/bin/load_super_image.sh`
Vendor tool shipped to `/usr/bin`: extracts an Android `super` image, `mount`s `system_a/system_ext_a/product_a/vendor_a .img`, then `docker import … cix_android`. A **flashing/imaging dev tool present on the production image** (can mount/modify system images and manipulate Docker).

### 4.10 Vendor packages actually installed (live `dpkg -l`)
~40 `cix-*` packages — `cix-firmware, cix-gpu-driver, cix-gpu-umd, cix-gpu-test, cix-npu-driver, cix-npu-umd, cix-npu-onnxruntime, cix-dpu-ddk, cix-isp-driver, cix-isp-umd, cix-vpu-driver, cix-vpu-test, cix-wlan, cix-bt-driver, cix-audio-dsp, cix-cpipe, cix-csidma-driver, cix-hdcp2, cix-optee, cix-llama-cpp, cix-whisper-cpp, cix-mnn, cix-tools, cix-ltp, cix-unit-test, cix-grubcfg, cix-debian-misc, cix-common-misc, cix-bkup, cix-env, cix-gstreamer, cix-mesa, cix-libdrm, cix-libglvnd, cix-sd-demo, cix-noe-umd` — plus **`cixbot`**, `gnome-core`, `audio-chat-gradio`, `chatbot-gradio`, `image-multichat-gradio`, `rag-chat-gradio`, `irqbalance`, `network-manager`, and the vendor kernel `linux-image/-headers-6.6.10-cix-build-generic`.

### 4.11 Telemetry endpoints in the build
The build scripts embed **no C2**. The "phone-home-adjacent" defaults are the Chinese DNS (`114.114.114.114`) and the USTC HTTP apt mirror in `postinstall_base`/`desktop` scripts. App-layer endpoints (OpenAI API, `jira.cixtech.com`, `172.16.64.11`) live in the **binaries**, not the build scripts.

### 4.12 Repo-default vs live-board divergence (important)
| Vendor default (repo) | Live board |
|---|---|
| root password emptied (`root::0:0`) | root locked (`*`) — remediated |
| getty tty1 root autologin | **present + enabled — NOT remediated (F-01)** |
| user `cix` / password `cix` / sudo | no `cix` user |
| GDM autologin `cix` (or `root`) | GDM autologin off (`mini`, nonexistent user) |
| LightDM `autologin-user=root` + PAM root-check disabled | lightdm.conf has it, but lightdm **disabled**; GDM3 active (F-02 latent) |
| apt `http://mirrors.ustc.edu.cn` | `deb.debian.org`/`security.debian.org` (signed) + NVIDIA HTTPS |
| DNS `114.114.114.114`/`8.8.8.8` | LAN DNS via NetworkManager |

The board is a **hardened/modified variant** of the vendor image, but it **retains** the tty1 root-autologin override, sshd password auth + PAM `nullok`, no firewall, no kernel lockdown, and the broad vendor surface.

---

## 5. FINDINGS TABLE

Severity: **H**igh / **M**ed / **L**ow / **I**nfo. "Status" = verified-remediated / open / latent / observed. Remediations are recommendations only (exact reversible command); **none were executed.**

| ID | Sev | Finding | Evidence (command → result) | Reversible remediation | Status |
|----|-----|---------|------------------------------|--------------------------|--------|
| F-01 | **H** | Root autologin on tty1 enabled (vendor default) | `cat /etc/systemd/system/getty@tty1.service.d/override.conf` → `ExecStart=-/sbin/agetty --autologin root --noclear %I 38400 linux`; `systemctl is-enabled getty@tty1` → `enabled`. Source: `postinstall_base.sh`. Serial `ttyAMA2` present. | `rm /etc/systemd/system/getty@tty1.service.d/override.conf && systemctl daemon-reload` (or `systemctl disable getty@tty1`) | **OPEN** (verified live) |
| F-02 | **H** | LightDM configured for root autologin (latent) | `grep -n '^autologin' /etc/lightdm/lightdm.conf` → `126:autologin-user=root`, `127:autologin-user-timeout=0`; vendor also comments out PAM root guard. `systemctl is-active lightdm` → `inactive` (GDM3 active). | Comment those two lines, e.g. `sed -i 's/^autologin-user=root/#autologin-user=root/;s/^autologin-user-timeout=0/#autologin-user-timeout=0/' /etc/lightdm/lightdm.conf` | **LATENT** (vendor default; DM not active) |
| F-03 | **H/M** | SSH password auth enabled + PAM `nullok` | `sshd -T` → `passwordauthentication yes`; `/etc/pam.d/common-auth` → `pam_unix.so nullok`. `yonneh` (sudo) has a password → brute-forceable over SSH on both wired+wifi. Root SSH login blocked (`prohibit-password`). | Add to `/etc/ssh/sshd_config.d/90-hardening.conf`: `PasswordAuthentication no` + `KbdInteractiveAuthentication no`; remove `nullok` from common-auth; `systemctl restart ssh` | **OPEN** |
| F-04 | **M/H** | No host firewall; netfilter subsystem erroring | `systemctl --failed` → `nftables.service failed`; `nft list ruleset` → "cache initialization failed"; `iptables -S` → "Could not fetch rule set generation id"; ufw absent. Listeners bind 0.0.0.0 on both interfaces. | Fix netfilter then load a default-deny inbound ruleset (e.g. `nft -f /etc/nftables.conf`); investigate the netfilter module error first | **OPEN** |
| F-05 | **M** | No kernel lockdown; unsigned modules loadable; 7 vendor OOT modules | `/sys/kernel/security/lockdown` absent; `CONFIG_SECURITY_LOCKDOWN_LSM is not set`; `CONFIG_MODULE_SIG is not set`; `lsmod`+`modinfo -n` → amvx/aipu/rtl_wlan/rtl_btusb/mali_kbase/memory_group_manager/protected_memory_allocator from `extra/` | Enable Secure Boot + kernel lockdown + module signing (BIOS + kernel rebuild) — larger change | **OPEN** |
| F-06 | **M** | Kernel info leak to unprivileged users | `sysctl kernel.dmesg_restrict kernel.kptr_restrict` → `0`/`0`; `/dev/kmsg` `crw-r--r--` (world-readable); no Yama ptrace_scope | `sysctl -w kernel.dmesg_restrict=1 kernel.kptr_restrict=1` (persist in `/etc/sysctl.d/99-hardening.conf`) | **OPEN** |
| F-07 | **M** | Vendor rc.local makes remoteproc sysfs world-writable | `/etc/rc.local` → `chmod 0666 /sys/class/remoteproc/remoteproc*/name` and `.../state` | Remove those two `chmod` lines from `/etc/rc.local` | **OPEN** |
| F-08 | **L/M** | pstore/ramoops crash dumps persist on disk | `systemctl is-enabled systemd-pstore` → enabled; `/var/lib/systemd/pstore/{console-ramoops-0,dmesg-ramoops-0,dmesg.txt}`; keyword scan: 1×"password" in each dmesg dump, **no keys/tokens** | Review then `rm /var/lib/systemd/pstore/*` (optionally `systemctl mask systemd-pstore`) if dumps are sensitive | **OPEN** (low sensitivity observed) |
| F-09 | **L** | debugfs/configfs mounted rw | `mount` → `debugfs /sys/kernel/debug (rw)`, `configfs /sys/kernel/config (rw)` | Avoid mounting debugfs on production (or mount ro); not a one-liner — recommend masking/removing from fstab | **OPEN** |
| F-10 | **I/L** | Large vendor surface; `cix-gpt` unowned; `cix-tool` hard-codes LAN endpoint | `dpkg -S /usr/bin/cix-gpt` → no owner; `/usr/bin/cix-tool` → `cix-common-misc`, contains `http://172.16.64.11/cix`; cixbot = Electron app w/ setuid `chrome-sandbox`, OpenAI API refs; ~40 `cix-*` pkgs; `/usr/share/cix` on PATH+LD_LIBRARY_PATH | None required if unused. To remove unwanted: `apt remove --purge <pkg>` / delete the specific binary (reversible via apt/dpkg) | **OBSERVED** (not running, no beaconing) |
| F-11 | **I** | apt over HTTP; vendor mirror defaults | Live `/etc/apt/sources.list` → `http://deb.debian.org/...` + `http://security.debian.org/...` (GPG-signed, automatic keys in `/etc/apt/trusted.gpg.d/`) + NVIDIA `https://... signed-by=...`; vendor scripts default to `http://mirrors.ustc.edu.cn` (not live) | Optional: switch to `https://deb.debian.org` | **OBSERVED** (live uses signed official Debian) |
| F-12 | — | rpcbind removed from runtime | `systemctl is-enabled rpcbind rpcbind.socket` → `disabled`/`disabled`; no `:111`/`:2049` listener. Previously returned via socket activation; both now disabled. Package+binary+init.d still installed. | To fully remove: `apt remove --purge rpcbind` (recommendation only) | **VERIFIED** not listening; package present |
| F-13 | — | vsftpd disabled | `systemctl is-enabled vsftpd` → `disabled`; no `:21` listener. Package installed. | `apt remove --purge vsftpd` if unwanted | **VERIFIED** disabled |
| F-14 | — | iperf3 benign (operator-kept) | `iperf3.service` → `User=iperf3` (dedicated locked account); listens `*:5201` (all interfaces, no auth). Vendor-default install. | None (kept per operator). Note: all-interface bind + no auth = anyone on wired/wifi can run iperf3 tests. | **VERIFIED** benign per operator |
| F-15 | — | No empty/weak hashes, no lingering, no vendor cron/timers, no orphan setuid, no file caps, no world-writable files, stock sudoers | §1.4, §1.6, §1.7, §1.8, §1.9, §1.10 (commands shown) | n/a | **VERIFIED** (negatives; searches run as listed) |

### Negative-result searches performed (so "cannot prove a negative" is bounded)
- Empty password hashes: `awk -F: 'length($2)==0{print $1}' /etc/shadow` → none.
- Orphan setuid: every setuid binary resolved to a package via `dpkg -S /bin/<name>` (usrmerge path caveat documented).
- File caps: `getcap -r /usr /opt /usr/local /bin /sbin` → empty.
- World-writable: `find /etc /usr /opt /home /root /srv /boot -xdev -type f -perm -0002` → empty.
- Vendor cron/timers: `/etc/cron*`, `crontab -l`, `systemctl list-timers --all` → stock only.
- Lingering: `/var/lib/systemd/linger/` empty; `loginctl list-users` all `LINGER=no`.
- `172.16.64.11` in cixbot: `grep -a -r '172.16.64.11' /opt/` → not in cixbot/app.asar (only `/opt/ltp` test fixtures); the string is in `/usr/bin/cix-tool`.
- Outbound telemetry: `ss -tnp state established` → only the two inbound SSH sessions; no cixbot/vendor process running.

---

## Top findings (summary)
1. **F-01 Root autologin on tty1 is enabled** (vendor `postinstall_base.sh` default, still live) — physical/serial access yields a passwordless root shell. Highest priority.
2. **F-03 SSH password auth + PAM `nullok`** — `yonneh` (sudo) is brute-forceable over SSH on both networks; the hardening drop-in never disabled password auth.
3. **F-04 No firewall** and the netfilter subsystem is erroring (nftables unit failed) — all services bind 0.0.0.0 on wired + wifi.
4. **F-02 LightDM root-autologin config is present but latent** (LightDM disabled; GDM3 active with autologin off) — a landmine if LightDM is ever enabled.
5. **F-05/F-06/F-07 Kernel posture**: no lockdown, unsigned modules loadable (7 vendor OOT modules), `dmesg_restrict=0`/world-readable `/dev/kmsg`, and vendor `rc.local` chmods remoteproc sysfs `0666`.
6. **Vendor surface is large but currently inert**: cixbot (Electron, setuid chrome-sandbox, OpenAI API client), unowned `cix-gpt`, `cix-tool` (hard-coded `172.16.64.11/cix`), ~40 `cix-*` packages — none running, no beaconing observed. The lead's `172.16.64.11/cix` endpoint belongs to **cix-tool**, not cixbot.
7. **Verified-remediated**: rpcbind (service+socket disabled, not listening), vsftpd (disabled), root account locked, no empty hashes. iperf3 kept per operator (benign, dedicated user).

---

## CORRECTION & POSTURE RE-SWEEP — appended 2026-12-22T05:16Z (append-only)

> Appended per the `docs/audit/**` append-only rule; no text above is altered. The original **F-01 row (§5, line 267)** and **summary item 1 (line 296)** contain a **serial-console** claim that is **wrong**; this section retracts it by addition. All board reads below are read-only, stamped UTC.

### A. Retraction — the autologin was NOT on the serial console

**Wrong claim (original §3.1 / §5 F-01 / summary #1):** that the `ttyAMA2` serial console yields passwordless root, tying the getty autologin override to serial access ("physical/serial access yields a passwordless root shell").

**Live evidence it is wrong (2026-12-22T05:15:45Z–05:16:29Z):**
- The override was `/etc/systemd/system/getty@tty1.service.d/override.conf` → that is **`getty@tty1`** = virtual console 1, the **GDM/local seat**, *not* the serial port.
- `systemctl cat serial-getty@ttyAMA2.service` → only the stock `/lib/systemd/system/serial-getty@.service` (no fragment appended).
- `ls /etc/systemd/system/serial-getty@ttyAMA2.service.d/` → **"No such file or directory"** → **no serial-getty autologin override exists.**
- Therefore the serial console (`ttyAMA2,115200`, present in `/proc/cmdline`) presents a **normal login prompt**, and root is locked (`/etc/shadow` field `*`), so **serial root login is not passwordless.** The "serial → passwordless root" claim is **retracted**.

### B. Actual finding + remediation (as measured)

**Finding (corrected scope):** vendor `postinstall_base.sh` wrote `/etc/systemd/system/getty@tty1.service.d/override.conf` (**87 B**, mtime **2025-05-29 01:43:13 UTC**) = `ExecStart=-/sbin/agetty --autologin root --noclear %I 38400 linux`, with `getty@tty1` **enabled** → passwordless **root autologin on tty1 (the GDM/local seat)**. This is a physical/local-seat access vector (monitor+keyboard, or the GDM seat) — **not** a serial-port vector.

**Remediation performed by the operator; verified read-only by me:**

| Step | Evidence (query → result) | UTC |
|---|---|---|
| override.conf moved to backup | `stat /root/backups/20261222/getty-tty1-autologin.conf` → `size=87 mtime=2025-05-29 01:43:13 +0000`; dir `/root/backups/20261222/` dated `Dec 22 05:03` | 05:15:45 |
| drop-in directory removed | `ls /etc/systemd/system/getty@tty1.service.d/` → **"No such file or directory"** | 05:15:45 |
| `daemon-reload` done; effective unit carries no autologin | `systemctl cat getty@tty1 \| grep -i -e autologin -e 'service\.d' -e override` → **no match (rc=1)** | 05:16:29 |
| effective ExecStart is stock (no `--autologin`) | `systemctl show getty@tty1 -p ExecStart --value` → `argv[]=/sbin/agetty -o -p -- \u --noclear - $TERM` (login-prompt form; **no `--autologin root`, no `38400`**) | 05:16:29 |
| nothing re-armed it (current state) | `/run/systemd/generates/` → **absent**; `/etc/systemd/system/` getty entries → only the standard `getty.target.wants` enablement dir (no override); GDM `daemon.conf:11 AutomaticLoginEnable = false`, `:12 AutomaticLogin = mini` (user `mini` does not exist); LightDM `disabled`/`inactive` | 05:15:45–05:16:29 |
| tty1/display never restarted | operator-reported; the GDM session was still up in `ps`. **Not independently provable read-only** → `[ABSENCE-UNVERIFIED]` for the "never" claim. | — |

**Net:** the tty1 root-autologin vector is **closed (verified)**. tty1 still runs a getty (`getty.target.wants` present) but now prompts for credentials; root is locked, so there is no passwordless root on the seat. **F-01 status → REMEDIATED (verified).** The predictive claim that "no future vendor script/generator will re-arm it" is `[ABSENCE-UNVERIFIED]`.

### C. Live posture re-sweep — inbound exposures (one row each; exact query + UTC)

Pre-firewall state, captured before the operator's `msr1-netwall.service` (iptables-legacy default-drop on INPUT) lands. **v4/v6 rule counts will change mid-window.** Read-only; nothing was "fixed."

| # | Inbound exposure / bind | Owner (unit) | Exact query | UTC | Misstating doc `path:line` |
|---|---|---|---|---|---|
| E1 | **tcp/22 sshd** — `*:22` (IPv6 wildcard `::`, dual-stack; v4-mapped peers seen) | sshd (`ssh.service` + `ssh.socket`) | `ss -tlnp`; `ss -6 -tulpan` | 2026-12-22T05:14:48Z | `services.md:121`; `R1.md:21-22`; `lan.md:95-96` |
| E2 | **tcp/5201 iperf3** — `*:5201` dual-stack, no auth | iperf3 (`iperf3.service`, `User=iperf3`) | `ss -tlnp`; `ss -6 -tulpan` | 05:14:48Z | `services.md:121` |
| E3 | **udp/5353 avahi (mDNS)** — `0.0.0.0:5353` (v4) **and** `*:5353` (v6 `::`) | avahi-daemon (`avahi-daemon.socket`) | `ss -ulpan`; `ss -6 -tulpan` | 05:14:48Z | `services.md:121` |
| E4 | **udp/546 NetworkManager DHCPv6 client** — `[fe80::a2a6:9979:377b:e16a]:546` (v6 link-local) | NetworkManager | `ss -6 -tulpan` | 05:14:48Z | (none — docs omit v6) |
| P1 | **SSH auth posture**: `permitrootlogin without-password` + `passwordauthentication yes` + `kbdinteractiveauthentication no` | sshd | `sshd -T \| grep -Ei 'permitrootlogin\|passwordauthentication\|kbdinteractive'` | 05:15:46Z | `services.md:121`, `R1.md:21-22` |
| P2 | **PAM `nullok`**: `/etc/pam.d/common-auth:17 auth [success=1 default=ignore] pam_unix.so nullok` | pam | `grep -n nullok /etc/pam.d/common-auth` | 05:15:46Z | (as P1) |
| P3 | **No working firewall / zero filtering**: `nftables.service` enabled-but-**failed** (`/etc/nftables.conf:6:8-12 Error: Could not process rule: Operation not supported` at `chain input`); kernel `CONFIG_IP_NF_IPTABLES=y`, `CONFIG_IP6_NF_IPTABLES=y` (no `CONFIG_NF_TABLES=y` found); **legacy pre-state** `iptables-legacy -S` → `-P INPUT/FORWARD/OUTPUT ACCEPT`, no rules; `ip6tables-legacy -S` → `-P INPUT/FORWARD/OUTPUT ACCEPT`, **zero v6 rules**; `nft list ruleset` → netlink error | nftables / iptables | `systemctl status nftables`; `grep CONFIG_IP_NF_IPTABLES= /boot/config-$(uname -r)`; `iptables-legacy -S`; `ip6tables-legacy -S`; `nft list ruleset` | 05:14:49Z / 05:15:46Z | `services.md:121`, `R1.md:21-22`, `lan.md:95-96` |
| P4 | **IPv6 internet reachability**: global `2600:6c4a:60f0:7f50::13c1/128` + `2600:6c4a:60f0:7f50:ebde:4c1e:2576:2b8c/64`, ULA `fd00:5a9b:4a9b:1ed5:a66f:7b5f:b82f:5c50/64` on `wlp97s0`; listeners bind `::` → reachable over v6 regardless of any v4 filtering | kernel / NetworkManager | `ip -6 addr show scope global`; `ss -6 -tulpan` | 05:14:48Z | (docs omit v6; their "INPUT DROP / local-only" misses it) |
| P5 | **Live v4 addrs**: `10.255.0.2/24` (`enP2p1s0` wired) + `192.168.1.124/24` (`wlp97s0` wifi) — docs claim wifi **static `192.168.1.209`** (wrong; live is `.124`) | NetworkManager | `ip -br addr` | 05:14:48Z | `lan.md:13`, `R1.md:18` |
| P6 | **Admin SSH sessions, one per subnet**: wifi peer `192.168.1.120:62337` (sshd pid 1840); wired peer `10.255.0.3` (sshd pids 7176/2124/2092, ports 53681/55634); `who` → `yonneh pts/0 (10.255.0.3)` | sshd | `ss -tnp state established`; `who` | 05:14:48Z | (state fact, not a doc claim) |
| P7 | **Latent LightDM root autologin**: `/etc/lightdm/lightdm.conf:126 autologin-user=root`, `:127 autologin-user-timeout=0`; LightDM `disabled`/`inactive`; GDM3 active, `AutomaticLoginEnable=false` | lightdm / gdm3 | `grep -n '^autologin-user' /etc/lightdm/lightdm.conf`; `systemctl is-enabled lightdm`; `systemctl is-active lightdm gdm3`; `grep -n AutomaticLogin /etc/gdm3/daemon.conf` | 05:15:46Z | (latent; no doc claim) |
| P8 | **ModemManager running**: `active`, pid 704 root | ModemManager | `systemctl is-active ModemManager`; `ps -e -o pid,user,comm \| grep -i modem` | 05:15:46Z | (attack-surface note) |

**Doc lines that currently misstate R1's posture (lead fixes; I cite only, path:line):**
- `C:\Projects\docs\services.md:121` — R1 registry row asserts "`INPUT` is `DROP`, no rule → local-only". False: no working firewall (P3); listeners bind `0.0.0.0`/`::` on both subnets **and** global IPv6 (P4).
- `C:\Projects\docs\hardware\R1.md:18` — wifi "**192.168.1.209**/24". Live is `192.168.1.124` (P5).
- `C:\Projects\docs\hardware\R1.md:21-22` — "R1's `INPUT` policy is `DROP` with only SSH permitted from `192.168.1.0/24`". False (P3); SSH is also reachable from `10.255.0.0/24` (P6) and over global IPv6 (P4).
- `C:\Projects\docs\hardware\R1.md:106` — "no `INPUT` rule for 8080, so it answers the box itself only". False premise: with no firewall, absence of a rule does not make a port local-only.
- `C:\Projects\docs\lan.md:13` — R1 wifi "`192.168.1.209`". Live `.124` (P5).
- `C:\Projects\docs\lan.md:95-96` (and the `:93` address) — "R1's `INPUT` policy is `DROP` with only SSH allowed from that subnet". False (P3); address `.209` wrong (P5).

### D. Remediation read-backs (JOB 3)

**(a) autologin — break attempt.** Read-back in §B. Effective `getty@tty1` ExecStart = stock `agetty -o -p -- \u --noclear - $TERM`; no `--autologin`; no drop-in dir; no generated unit (`/run/systemd/generates/` absent); GDM autologin off; backup retained at `/root/backups/20261222/getty-tty1-autologin.conf` (87 B, mtime 2025-05-29). **Not re-armed (current state).** Any future re-arm by an unseen vendor script/generator: `[ABSENCE-UNVERIFIED]`.

**(b) time — `timedatectl` read-back (2026-12-22T05:15:46Z), verbatim:**
```
               Local time: Tue 2026-12-22 05:15:46 UTC
           Universal time: Tue 2026-12-22 05:15:46 UTC
                 RTC time: Tue 2026-12-22 05:15:45
                Time zone: UTC (UTC, +0000)
System clock synchronized: yes
              NTP service: active
          RTC in local TZ: no
```
`systemd-timesyncd`: `active` + `enabled`. → Local = Universal; `Time zone: UTC (+0000)`; `RTC in local TZ: no`; NTP active. **All four expected conditions met.**

> Note: `C:\Projects\docs\meta\citation-integrity-2026-12-21.md` was cited by the lead but is **not readable** from this session (`read` and `grep` both return path-not-found although `glob` lists it). The `[ABSENCE-UNVERIFIED]` tag is applied per the rule as stated inline by the lead.