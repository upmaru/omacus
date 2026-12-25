"""Runs a command in a terminal of its own and answers its questions.

  answer.py ANSWER [--incus ANSWER] [--first COMMAND | --then ^C|SIGNAL] -- COMMAND...

An answer is typed as it is, with \\n for Enter, ^C and ^D, and @ for the words that the
question wants. `--incus` answers whether setup may ask Incus, which is otherwise a no.
ANSWER is for the plan. `--first` runs before that is typed. `--then` presses Ctrl-C or sends a signal to every program in the
terminal shortly after setup began to make changes. Exits like the command, or with 128 and the signal that ended it.
"""
import os, pty, re, select, signal, subprocess, sys, time

split = sys.argv.index("--")
answer, command = sys.argv[1], sys.argv[split + 1:]
option = sys.argv[2:split]
incus = "\\n"
if option[:1] == ["--incus"]:
    incus, option = option[1], option[2:]
option = option or [None]
first = option[1:] if option[0] == "--first" else []
then = option[1] if option[0] == "--then" else None


def keys(answer, seen):
    words = re.findall(rb"type: (.*?)\r?\n", seen)[-1].decode()
    answer = answer.replace("@", words).replace("\\n", "\n")
    return answer.replace("^C", "\x03").replace("^D", "\x04").encode()


pid, terminal = pty.fork()
if pid == 0:
    # A shell makes background jobs ignore Ctrl-C, and that would be inherited.
    signal.signal(signal.SIGINT, signal.SIG_DFL)
    os.execvp(command[0], command)

seen, asked, end = b"", 0, time.time() + 20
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
    if seen.count(b"Anything else is a no: ") > asked:
        asked += 1
        if asked == 1 and b"type: ask incus" in seen:
            os.write(terminal, keys(incus, seen))
            continue
        if first:
            subprocess.run(first, check=True)
        os.write(terminal, keys(answer, seen))
    if then and b"Applying." in seen:
        time.sleep(0.6)
        if then == "^C":
            os.write(terminal, b"\x03")
        else:
            os.killpg(os.tcgetpgrp(terminal), getattr(signal, "SIG" + then))
        then = None
else:
    os.kill(pid, signal.SIGKILL)
sys.stdout.write(seen.decode().replace("\r\n", "\n"))
code = os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])
sys.exit(code if code >= 0 else 128 - code)
