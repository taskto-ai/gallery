import os
import pty
import re
import sys
import time

answer, command = sys.argv[1], sys.argv[2:]
prompt = re.compile(rb"(?i)(pass ?phrase|password)[^\n]*:")
pid, terminal = pty.fork()
if pid == 0:
    os.execv(command[0], command)
said = b""
answered = 0
while True:
    try:
        part = os.read(terminal, 4096)
    except OSError:
        break
    if not part:
        break
    said += part
    while answered < len(prompt.findall(said)):
        time.sleep(0.1)
        os.write(terminal, answer.encode() + b"\n")
        answered += 1
sys.stdout.write(said.decode().replace("\r\n", "\n"))
sys.exit(os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]))
