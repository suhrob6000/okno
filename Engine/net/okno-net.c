// Соединяет Windows с сетью Mac: кадры vmnet <-> сокет QEMU (4 байта длины, потом кадр).
// Права администратора нужны только чтобы открыть vmnet; сразу после этого программа от них отказывается.
#include <errno.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <arpa/inet.h>
#include <unistd.h>
#include <grp.h>
#include <vmnet/vmnet.h>

static int full(int fd, void *data, size_t n, int out) {
    char *p = data;
    while (n) {
        ssize_t k = out ? write(fd, p, n) : read(fd, p, n);
        if (k < 0 && errno == EINTR) continue;
        if (k <= 0) return 0;
        p += k; n -= k;
    }
    return 1;
}

int main(int argc, char **argv) {
    if (argc != 5) { fprintf(stderr, "okno-net интерфейс сокет uid gid\n"); return 2; }
    uid_t uid = (uid_t)strtoul(argv[3], 0, 10); gid_t gid = (gid_t)strtoul(argv[4], 0, 10);
    if (uid == 0 || strlen(argv[2]) >= sizeof(((struct sockaddr_un *)0)->sun_path)) return 2;
    signal(SIGPIPE, SIG_IGN);
    xpc_object_t want = xpc_dictionary_create(NULL, NULL, 0);
    xpc_dictionary_set_uint64(want, vmnet_operation_mode_key, VMNET_BRIDGED_MODE);
    xpc_dictionary_set_string(want, vmnet_shared_interface_name_key, argv[1]);
    dispatch_queue_t queue = dispatch_queue_create("okno.net", DISPATCH_QUEUE_SERIAL);
    dispatch_semaphore_t ready = dispatch_semaphore_create(0);
    __block vmnet_return_t status = VMNET_FAILURE;
    __block uint64_t limit = 0;
    interface_ref net = vmnet_start_interface(want, queue, ^(vmnet_return_t s, xpc_object_t p) {
        status = s;
        if (p) limit = xpc_dictionary_get_uint64(p, vmnet_max_packet_size_key);
        dispatch_semaphore_signal(ready);
    });
    if (!net) { fprintf(stderr, "vmnet недоступен\n"); return 1; }
    dispatch_semaphore_wait(ready, DISPATCH_TIME_FOREVER);
    if (status != VMNET_SUCCESS || limit == 0 || limit > 1 << 20) { fprintf(stderr, "vmnet: ошибка %d\n", status); return 1; }
    if (geteuid() == 0 && (setgroups(1, &gid) || setgid(gid) || setuid(uid) || setuid(0) == 0)) { fprintf(stderr, "не удалось сбросить права\n"); return 1; }

    int server = socket(AF_UNIX, SOCK_STREAM, 0);
    struct sockaddr_un at = { .sun_family = AF_UNIX };
    strlcpy(at.sun_path, argv[2], sizeof at.sun_path);
    unlink(argv[2]);
    umask(077);
    if (server < 0 || bind(server, (void *)&at, sizeof at) || listen(server, 1)) { perror("сокет"); return 1; }
    struct pollfd wait = { server, POLLIN, 0 };
    if (poll(&wait, 1, 60000) <= 0) { unlink(argv[2]); return 1; }
    int peer = accept(server, NULL, NULL);
    close(server); unlink(argv[2]);
    if (peer < 0) return 1;

    char *in = malloc(limit + 4), *out = malloc(limit);
    vmnet_interface_set_event_callback(net, VMNET_INTERFACE_PACKETS_AVAILABLE, queue, ^(interface_event_t e, xpc_object_t info) {
        for (;;) {
            struct iovec v = { in + 4, limit };
            struct vmpktdesc d = { .vm_pkt_size = limit, .vm_pkt_iov = &v, .vm_pkt_iovcnt = 1 };
            int n = 1;
            if (vmnet_read(net, &d, &n) != VMNET_SUCCESS || n < 1) return;
            uint32_t size = htonl((uint32_t)d.vm_pkt_size);
            memcpy(in, &size, 4);
            if (!full(peer, in, d.vm_pkt_size + 4, 1)) exit(0);
        }
    });
    for (;;) {
        uint32_t size;
        if (!full(peer, &size, 4, 0)) break;
        size = ntohl(size);
        if (size == 0 || size > limit || !full(peer, out, size, 0)) break;
        struct iovec v = { out, size };
        struct vmpktdesc d = { .vm_pkt_size = size, .vm_pkt_iov = &v, .vm_pkt_iovcnt = 1 };
        int n = 1;
        vmnet_write(net, &d, &n);
    }
    return 0;   // vmnet закрывается вместе с процессом
}
