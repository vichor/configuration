# Portable Git and Cmder settings

Copy this **entire folder** to the destination Windows machine. Install Git for
Windows and Cmder first, then close Cmder.

Run from PowerShell (no administrator rights normally needed):

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install-DevSettings.ps1 -CmderRoot 'C:\Tools\Cmder'
```

Replace the example Cmder path with your installation path. If your Cmder config
lives outside its installation, pass `-CmderConfigDirectory 'D:\CmderConfig'`
instead. To install only Git settings and helpers, use `-SkipCmder`.

## What it installs

- Git aliases: `st`, `branchismerged`, `bim`, and `aliases`.
- Your Git `http.sslbackend` setting.
- Both original `git-branchismerged` helper files.
- Cmder aliases (including `gl` and `gla`), user profiles, Clink settings, and
  prompt Lua files.

Git files go into `%LOCALAPPDATA%\PortableDevSettings` by default. Override with
`-InstallDirectory`. The installer includes the bundled configuration from your
global Git configuration and adds the install directory to your **user PATH**.
Other global settings are preserved; the bundled aliases and SSL backend take
precedence. Repository-local Git settings can still override global settings.

Cmder files with the same names are **replaced**, not merged. Before replacement,
existing files are copied to a timestamped `backups` folder under the install
directory, along with existing global Git config files and the original user
PATH. Close Cmder first so it does not overwrite the installed settings on exit.
Errors stop installation; changes already made are not automatically rolled back.

Git identity, credentials, SSH keys, command history, installed applications,
and machine-specific ConEmu window/task settings are **not copied**.
Authenticate separately and configure Git identity if needed:

```powershell
git config --global user.name 'Your Name'
git config --global user.email 'you@example.com'
```

Restart terminals after installation, then check in Cmder:

```cmd
git aliases
git bim help
alias gla
```

Running the installer again does not add duplicate Git includes or PATH entries.
`-NoPersistPath` is available for testing: it changes only the current process
PATH, not the saved user environment.
