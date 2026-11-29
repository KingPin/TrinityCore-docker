# Windows and macOS

Linux is the supported system. These notes are best effort.

## Steps

1. Install Docker Desktop. Use the WSL 2 backend on Windows.
2. Open a terminal in your project folder.
3. Set `WOW_CLIENT_DIR` in `.env` with forward slashes, for example `C:/Games/WoW` on Windows or `/Users/you/Games/WoW` on macOS.
4. On Docker Desktop, allow the drive or folder under Settings, Resources, File sharing.
5. Follow the [README](../README.md) from the extract step.

## Warnings

- Extraction is much slower here. Reading the client through a shared folder is slow. Expect it to take longer than on Linux.
- Raise the memory and CPU limits in Docker Desktop before you extract.
- On Windows, WSL 2 gives the best speed. Put the project folder inside the WSL file system, not under `C:`.
- Players need to reach the host. Open ports 3724 and 8085 in the system firewall. See [Connecting](connect.md).
