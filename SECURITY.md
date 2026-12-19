# Security Policy

## Privilege Model & Security Boundaries

`Android-USB-Mac` splits functionality strictly across two processes to minimize attack surface:

1. **Menu Bar App (`AndroidUSBMacApp`)**: Runs as the unprivileged logged-in user. Handles UI, user preferences, notifications, and optional user-space `adb` invocation (reusing the user's existing `~/.android/adbkey`). It never elevates privileges.
2. **Privileged Daemon (`HelperDaemon` / `com.androidusbmac.helper`)**: Runs as `root` via `launchd` (`/Library/LaunchDaemons/com.androidusbmac.helper.plist`). It performs only operations that macOS requires root privileges for:
   - USB RNDIS bridging over `libusb` + `/dev/bpf*` + `feth` virtual Ethernet pairs;
   - `SystemConfiguration` (`SCPreferences`) network service registration and `ServiceOrder` management;
   - Scoped `pf` sub-anchor (`com.apple/com.androidusbmac`) IPv6 leak-protection rules.

### Hardening Measures

- **Zero Kernel Extensions**: No `.kext`, no SIP weakening, and no lowered boot security policy.
- **Zero Dynamic Third-Party Libraries in Root Daemon**: `HelperDaemon` statically links `libusb-1.0.a` and is verified by `otool -L` during bundling, installation, and CI to depend strictly on `/usr/lib/*` and `/System/Library/*`. This prevents local privilege escalation (LPE) via user-writable Homebrew/MacPorts `.dylib` replacement.
- **IPC Peer Authentication (`peer_auth.c`)**: The Unix domain socket `/var/run/android-usb-mac.sock` is created by `launchd` with `root:admin` (`0660`). Every incoming connection is authenticated in the daemon using `SOL_LOCAL` + `LOCAL_PEERCRED` (along with `SCDynamicStoreCopyConsoleUser` and OpenDirectory `mbr_check_membership`) to verify that the peer belongs to the `admin` group (or `root`) and is associated with the active console session.
- **Scoped `pf` Sub-Anchor & Reference-Counted Rollback**: The daemon never executes `pfctl -d` or modifies the global `pf` ruleset. It enables `pf` with a reference token via `pfctl -E -a com.apple/com.androidusbmac -f -`, persists state under root-only `/var/db/android-usb-mac/state.json` (`0700` / `0600`), and rolls back exclusively via `pfctl -a com.apple/com.androidusbmac -F all` and `pfctl -X <pfToken>`.
- **Zero Modification to Existing Interfaces**: Built-in Wi-Fi and other physical interfaces are never disabled, reset, or overwritten.
- **Redacted Diagnostics**: Exported diagnostics redact device USB serial numbers by default to prevent accidental disclosure in public issue reports.

## Supported Versions

Security fixes are provided on the latest `main` branch and latest tagged release on macOS 15.0+.

## Reporting a Vulnerability

If you discover a security vulnerability (especially in `HelperDaemon`, `peer_auth.c`, IPC framing, `pf` rules, or installation scripts):

1. **Do not** open a public GitHub Issue with exploit details.
2. Report privately via GitHub Security Advisories (**Security → Advisories → Report a vulnerability**) on this repository.
3. Include a description of the issue, affected files/versions, reproduction steps, and potential impact.

We aim to acknowledge reports within 72 hours and coordinate a fix before public disclosure.
