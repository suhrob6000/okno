# Как guestfwd в QEMU: на каждое соединение запускает команду с сокетом вместо ввода и вывода.
import shlex, socket, subprocess, sys
s = socket.socket(); s.bind(('127.0.0.1', 0)); s.listen()
print(s.getsockname()[1], flush=True)
while True:
    c, _ = s.accept()
    subprocess.Popen(shlex.split(sys.argv[1]), stdin=c, stdout=c, stderr=subprocess.DEVNULL,
                     start_new_session=True)  # smbd в конце шлёт SIGTERM своей группе
    c.close()
