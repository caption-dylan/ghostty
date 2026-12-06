# SSH home — initial implementation

The SSH title-bar icon opens an independent native launcher tab, even when
Projects is not configured. OpenSSH handles host verification and interactive
authentication. The launcher never records passwords or private key contents.

- Add/edit/delete hosts and groups, move hosts via the group picker.
- Search in-memory metadata, sort, favorite, and view frequent connections.
- Launch native terminal tabs/windows; server name remains the title prefix.
- Use password prompts, local private keys, SSH agent or local SSH config aliases.
- Configuration is stored as an atomically written JSON file in Application Support.
- Deleting a group moves its servers to Ungrouped.

This is an initial implementation. Unified Keychain/CryptoKit vault, automatic
password authentication, batch import/export, splits, session lifecycle controls,
manual reorder controls, settings integration and performance measurement are
not included yet. The launch count records terminal launches, not authentication.

Validation on macOS: `macos/build.nu --configuration Debug`,
`macos/build.nu --configuration Release`, and `macos/build.nu --action test`.
