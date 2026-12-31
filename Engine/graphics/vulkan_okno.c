// Прослойка перед драйвером Vulkan из viogpu3d (vulkan_virtio.dll).
// Драйвер ждёт видеокарту через Sleep, а Windows округляет его до 16 мс. Прослойка включает точный таймер только в программе, которая пользуется Vulkan.
#include <windows.h>

typedef void (*Proc)(void);
// В 32-битных программах функции Vulkan вызываются по stdcall, в остальных это слово ничего не меняет.
typedef LONG (WINAPI *Negotiate)(UINT32 *);
typedef Proc (WINAPI *Get)(void *, const char *);

static INIT_ONCE once = INIT_ONCE_STATIC_INIT;
static HMODULE self;
static Negotiate negotiate;
static Get instance, physical;

static BOOL CALLBACK load(PINIT_ONCE o, void *p, void **c) {
    // Путь к драйверу лежит рядом, в vulkan_okno.txt: папка драйвера меняется с его версией.
    WCHAR path[MAX_PATH];
    char text[MAX_PATH * 3 + 1];
    DWORD n = GetModuleFileNameW(self, path, MAX_PATH), size = 0;
    if (n < 4 || n >= MAX_PATH) return TRUE;
    lstrcpyW(path + n - 3, L"txt");
    HANDLE file = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, 0, NULL);
    if (file == INVALID_HANDLE_VALUE) return TRUE;
    BOOL read = ReadFile(file, text, sizeof text - 1, &size, NULL);
    CloseHandle(file);
    if (!read) return TRUE;
    while (size && text[size - 1] <= ' ') size--;
    text[size] = 0;
    if (!MultiByteToWideChar(CP_UTF8, 0, text, -1, path, MAX_PATH)) return TRUE;
    HMODULE driver = LoadLibraryExW(path, NULL, LOAD_WITH_ALTERED_SEARCH_PATH);
    if (!driver) return TRUE;
    negotiate = (Negotiate)(void *)GetProcAddress(driver, "vk_icdNegotiateLoaderICDInterfaceVersion");
    physical = (Get)(void *)GetProcAddress(driver, "vk_icdGetPhysicalDeviceProcAddr");
    instance = (Get)(void *)GetProcAddress(driver, "vk_icdGetInstanceProcAddr");
    HMODULE winmm = LoadLibraryExW(L"winmm.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
    UINT (WINAPI *begin)(UINT) = winmm ? (void *)GetProcAddress(winmm, "timeBeginPeriod") : NULL;
    if (begin) begin(1);
    return TRUE;
}
static void ready(void) { InitOnceExecuteOnce(&once, load, NULL, NULL); }

__declspec(dllexport) LONG WINAPI vk_icdNegotiateLoaderICDInterfaceVersion(UINT32 *version) {
    ready();
    return negotiate ? negotiate(version) : -9;   // VK_ERROR_INCOMPATIBLE_DRIVER
}
__declspec(dllexport) Proc WINAPI vk_icdGetInstanceProcAddr(void *i, const char *name) {
    ready();
    return instance ? instance(i, name) : NULL;
}
__declspec(dllexport) Proc WINAPI vk_icdGetPhysicalDeviceProcAddr(void *i, const char *name) {
    ready();
    return physical ? physical(i, name) : NULL;
}
BOOL WINAPI DllMain(HINSTANCE module, DWORD reason, void *reserved) {
    if (reason == DLL_PROCESS_ATTACH) { self = module; DisableThreadLibraryCalls(module); }
    return TRUE;
}
