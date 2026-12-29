// Запускает программы QEMU, собранные как библиотеки.
// qemu:     argv: библиотека, затем параметры QEMU.
// qemu-img: библиотека лежит рядом, в ../Frameworks.
#include <dlfcn.h>
#include <libgen.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <pthread/qos.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int img(int argc, char **argv) {
    char self[PATH_MAX], real[PATH_MAX], path[PATH_MAX];
    uint32_t size = sizeof self;
    if (_NSGetExecutablePath(self, &size) || !realpath(self, real)) return 3;
    snprintf(path, sizeof path, "%s/../Frameworks/qemu-img.framework/Versions/A/qemu-img", dirname(real));
    void *lib = dlopen(path, RTLD_LAZY | RTLD_LOCAL | RTLD_FIRST);
    if (!lib) { fprintf(stderr, "%s\n", dlerror()); return 3; }
    int (*run)(int, char **) = dlsym(lib, "main");
    if (!run) { fprintf(stderr, "Неизвестная версия движка\n"); return 3; }
    return run(argc, argv);
}

int main(int argc, char **argv) {
    const char *name = strrchr(argv[0], '/');
    if (!strcmp(name ? name + 1 : argv[0], "qemu-img")) return img(argc, argv);
    if (argc < 2) return 2;
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
    void *lib = dlopen(argv[1], RTLD_LAZY | RTLD_LOCAL | RTLD_FIRST);
    if (!lib) { fprintf(stderr, "%s\n", dlerror()); return 3; }
    void (*init)(int, char **) = dlsym(lib, "qemu_init");
    int (*loop)(void) = dlsym(lib, "qemu_main_loop");
    void (*cleanup)(int) = dlsym(lib, "qemu_cleanup");
    if (!init || !loop || !cleanup) { fprintf(stderr, "Неизвестная версия движка\n"); return 3; }
    init(argc - 1, argv + 1);
    loop();
    cleanup(0);
    return 0;
}
