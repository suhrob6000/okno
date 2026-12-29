#!/bin/sh
# Okno для Linux: папки Mac в ~/Mac и общий буфер обмена.
# Запуск: sudo sh setup.sh
set -e
[ "$(id -u)" = 0 ] || exec sudo sh "$0" "$@"
user=${SUDO_USER:-$(getent passwd 1000 | cut -d: -f1)}
[ -n "$user" ] && [ "$user" != root ] || { echo "Запустите от обычного пользователя: sudo sh setup.sh / Run as a normal user with sudo"; exit 1; }

command -v spice-vdagent >/dev/null && ready=1
if command -v apt-get >/dev/null; then
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -q
  apt-get install -y -q bindfs spice-vdagent qemu-guest-agent
elif command -v dnf >/dev/null; then dnf install -y bindfs spice-vdagent qemu-guest-agent
elif command -v pacman >/dev/null; then pacman -S --noconfirm --needed bindfs spice-vdagent qemu-guest-agent
fi

cat > /usr/local/sbin/okno-folders <<'S'
#!/bin/sh
# Подключает папки Mac по списку с диска OKNO.
user=$1 uid=$(id -u "$1") gid=$(id -g "$1") home=$(getent passwd "$1" | cut -d: -f6)
mkdir -p /run/okno/cd /run/okno/raw
for i in 1 2 3 4 5 6 7 8 9 10; do [ -e /dev/disk/by-label/OKNO ] && break; sleep 1; done
mountpoint -q /run/okno/cd || mount -o ro /dev/disk/by-label/OKNO /run/okno/cd || exit 0
modprobe 9pnet_virtio 2>/dev/null
[ -d "$home/Mac" ] || install -d -o "$uid" -g "$gid" "$home/Mac"
tab=$(printf '\t') bad=0
while IFS="$tab" read -r tag mode name; do
  raw=/run/okno/raw/$tag to="$home/Mac/$name"
  mountpoint -q "$to" && continue
  mkdir -p "$raw"
  # cache=mmap: в несколько раз быстрее; закрытый файл сразу виден на Mac, а изменения с Mac — при открытии.
  mountpoint -q "$raw" || mount -t 9p -o "trans=virtio,version=9p2000.L,msize=512000,cache=mmap,$mode" "$tag" "$raw" || { bad=1; continue; }
  # Пустая папка закрыта от записи: иначе без подключения файлы остались бы внутри Linux.
  mkdir -p "$to"; chown root:root "$to"; chmod 555 "$to"
  o="$mode,force-user=$uid,force-group=$gid,chown-ignore,chgrp-ignore"
  # Большие блоки: в FUSE 2 их включают параметрами, в FUSE 3 они есть всегда, а параметры — ошибка.
  bindfs -o "$o,big_writes,max_read=1048576" "$raw" "$to" 2>/dev/null || bindfs -o "$o" "$raw" "$to"
  sleep 0.3; mountpoint -q "$to" || bad=1   # bindfs сообщает об успехе раньше, чем подключится
done < /run/okno/cd/folders
umount /run/okno/cd
exit $bad
S
chmod 755 /usr/local/sbin/okno-folders
cat > /etc/systemd/system/okno-folders.service <<S
[Unit]
Description=Okno: Mac folders
After=local-fs.target systemd-udev-settle.service
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/okno-folders $user
[Install]
WantedBy=multi-user.target
S
systemctl daemon-reload
systemctl enable okno-folders.service
# Повторный запуск: подключаем заново, вдруг изменились параметры.
awk '$1 ~ "^/run/okno/raw/" {print $2}' /proc/mounts | while read -r m; do umount "$(printf '%b' "$m")" || true; done
for m in /run/okno/raw/*; do ! mountpoint -q "$m" || umount "$m" || true; done
systemctl restart okno-folders.service || { echo "Папки Mac не подключились / Mac folders are not connected: journalctl -u okno-folders"; exit 1; }
systemctl start qemu-guest-agent 2>/dev/null || true   # часы после паузы
echo "Готово: папки Mac в ~/Mac / Done: Mac folders are in ~/Mac"
[ -n "$ready" ] || echo "Общий буфер обмена заработает после перезагрузки / Restart to enable the shared clipboard"
