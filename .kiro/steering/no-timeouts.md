# No command timeouts and no sleeping

Never use timeouts when running commands. Do not pass a timeout parameter to shell tools, and do not use timeout wrappers or flags (`timeout`, `Wait-Process -Timeout`, `--timeout`, etc.). Run commands such as `flutter analyze` and `flutter test` normally and let them finish.

Never use `Start-Sleep`, `sleep`, `timeout /t`, `Wait-Process`, or any polling loop that waits on a fixed delay (for example `Start-Sleep 115`). If a command is still running, read its output with the process tools or end your turn instead of sleeping.
