# Security Policy

> **This repository is archived.** It no longer accepts issues, pull requests or security reports, and no fixes will be released. You are welcome to fork it; see [ARCHIVE.md](ARCHIVE.md).

What the tool can do on your Mac, in case you review or fork it:

- It needs the Accessibility permission for Hammerspoon, which applies to every Hammerspoon script.
- It controls only the app with the bundle id `com.microsoft.Outlook`, and sends keystrokes only to it (`Cmd+,` and `Cmd+W`).
- It reads window texts to find the settings window. It stores and transmits nothing.
