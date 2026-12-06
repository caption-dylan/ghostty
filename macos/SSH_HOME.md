# SSH home

Open the SSH title-bar icon from any terminal or Projects tab. No Projects
directory is required. The launcher uses the existing native terminal surfaces,
tabs, windows and splits. Session labels report process state, not authenticated
connection success.

- Add/edit/delete servers and groups; explicit favorites and connection-count sorting;
  multi-keyword search and manual ordering via drag handles or up/down buttons; select a server and press Return.
- The SSH launcher uses the Projects search field and a single lazy adaptive card grid
  (356-point minimum card width). Only explicitly starred servers appear in Favorites;
  connecting to a server never adds it to Favorites or changes its group.
  Favorites are shortcuts to servers in their original groups;
  empty groups and groups without matching search results have no header.
  The toolbar group menu retains access to every saved group, including empty groups.
  server actions stay visible and cards use lightweight hover/selection borders.
- Launch in tab, window or right split (new tab fallback when no terminal exists).
- Open session lists, focus, close, or start a fresh connection.
- Preview pasted SSH commands, URLs, grouped records and literal config hosts;
  import JSON and local config aliases; export JSON or direct-host SSH Config.
- Configure defaults in the SSH settings category or launcher settings.
- Save passwords explicitly: one app-scoped Keychain item stores the random AES
  key; independently authenticated ciphertext is saved in the same atomic
  catalog transaction, not in per-server Keychain items.
- Saved passwords can be explicitly revealed or copied in the editor. Changing the target
  requires a new password or removal; deleting a server removes its ciphertext.
- Saved passwords are automatically supplied for explicit users on previously
  trusted direct hosts using a short-lived, owner-only Unix socket. The app
  executable enters helper mode before GUI/core initialization. The broker
  verifies same-user peer PID, executable path, launcher ancestry and the
  registered OpenSSH parent, allows one exact password prompt, and expires
  after 60 seconds. Automatic mode uses strict host-key checking, ignores
  SSH config, disables multiplexing and keyboard-interactive. New hosts,
  missing credentials and disabled automatic mode use interactive OpenSSH.
  An incorrect password or changed host key fails the automatic attempt;
  switch off automatic mode for manual retry. No password in argv, environment,
  terminal input or files. Signed-build integration tests are still required.
- Imported local aliases delegate complex configuration to OpenSSH at connection
  time; bounded recursive Include enumeration reads regular files under ~/.ssh.
  Unsupported paths/directives/blocks are not executed by the importer.
- No background network polling, auto-reconnect or startup SSH connection.

The catalog is stored in Application Support. The credential field is versioned,
written with owner-only permissions and excluded from exported catalogs.
Keychain availability and code-signing ACLs may still cause macOS authorization.

Validation: run macos/build.nu --configuration Debug,
macos/build.nu --configuration Release, and macos/build.nu --action test.
Actual macOS integration, Keychain and Instruments testing remain required.
