# Build and test Windows from your Mac

The repository has separate native clients. The Mac cannot compile WinUI 3 locally, so the supported workflow is:

```text
Mac/Codex -> SSH over your private LAN -> Windows .NET/WinUI toolchain
```

SSH runs commands and returns logs. To interact with the WinUI app, use Microsoft Remote Desktop (or another remote-desktop client) to the same Windows machine; SSH alone cannot display or drive the Windows desktop.

## One-time Windows setup

1. On the Mac, create a key if needed and copy the public key:

   ```bash
   ssh-keygen -t ed25519 -f ~/.ssh/meeting-flow-windows
   cat ~/.ssh/meeting-flow-windows.pub
   ```

2. On Windows, open PowerShell **as Administrator** in the repository and run:

   ```powershell
   .\windows\scripts\setup-ssh-server.ps1 -MacPublicKey 'ssh-ed25519 AAAA... mac-key'
   ```

   Add `-DisablePasswordAuthentication` only after key login succeeds. The script installs/enables OpenSSH Server, restricts its firewall rule to the Private profile, installs the key, and prints the LAN addresses.

3. On the Mac, verify the connection (replace the values):

   ```bash
   export MEETING_FLOW_WINDOWS_HOST=192.168.1.50
   export MEETING_FLOW_WINDOWS_USER=rayan
   export MEETING_FLOW_WINDOWS_REPO='C:\Users\rayan\Desktop\Project\Meeting Flow'
   ssh -i ~/.ssh/meeting-flow-windows "$MEETING_FLOW_WINDOWS_USER@$MEETING_FLOW_WINDOWS_HOST" 'hostname'
   ```

   Add `-i ~/.ssh/meeting-flow-windows` to `~/.ssh/config` for convenience:

   ```sshconfig
   Host meeting-flow-windows
       HostName 192.168.1.50
       User rayan
       IdentityFile ~/.ssh/meeting-flow-windows
       IdentitiesOnly yes
   ```

## Mac commands

From the repository root:

```bash
export MEETING_FLOW_WINDOWS_HOST=meeting-flow-windows
export MEETING_FLOW_WINDOWS_USER=rayan
export MEETING_FLOW_WINDOWS_IDENTITY="$HOME/.ssh/meeting-flow-windows"
./scripts/remote-windows.sh status
./scripts/remote-windows.sh build Release
./scripts/remote-windows.sh test Release
./scripts/remote-windows.sh parity Release
```

Use `ref` as the third argument to test a ref already present on the Windows checkout. The runner refuses to switch refs when the Windows working tree is dirty.

## Codex on the Mac

Open the repository on the Mac in Codex and run the wrapper from its terminal. Codex’s local coding context stays on the Mac, while build/test commands execute on Windows and stream back through SSH. If your Codex installation exposes a remote-host option, register the same Windows SSH endpoint there; otherwise the wrapper is the reliable project-level integration.

Keep both machines on the same private network, use a stable DHCP reservation for the Windows IP, and do not expose TCP 22 on the router or the public internet.
