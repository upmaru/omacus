"""Runs a command in a terminal of its own and answers its question.

  answer.py ANSWER [--first COMMAND] -- COMMAND...

ANSWER is typed as it is, with \\n for Enter, ^C and ^D. `--first` runs before the
answer is typed. Exits like the command, or with 128 and the signal that ended it.
"""
import os, pty, select, signal, subprocess, sys, time

split = sys.argv.index("--")
answer, first, command = sys.argv[1], sys.argv[3:split], sys.argv[split + 1:]
keys = answer.replace("\\n", "\n").replace("^C", "\x03").replace("^D", "\x04").encode()

pid, terminal = pty.fork()
if pid == 0:
    # A shell makes background jobs ignore Ctrl-C, and that would be inherited.
    signal.signal(signal.SIGINT, signal.SIG_DFL)
    os.execvp(command[0], command)

seen, asked, end = b"", False, time.time() + 20
while time.time() < end:
    if not select.select([terminal], [], [], 0.2)[0]:
        continue
    try:
        data = os.read(terminal, 65536)
    except OSError:
        break
    if not data:
        break
    seen += data
    if not asked and b"Anything else is a no: " in seen:
        asked = True
        if first:
            subprocess.run(first, check=True)
        os.write(terminal, keys)
else:
    os.kill(pid, signal.SIGKILL)
sys.stdout.write(seen.decode().replace("\r\n", "\n"))
code = os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])
sys.exit(code if code >= 0 else 128 - code)
