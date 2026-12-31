// Драйвер OpenGL для всех программ Windows: opengl32.dll берёт его из настроек видеокарты.
// Один файл годится программам ARM64 и x64, а сама Mesa (OpenGL поверх Vulkan) лежит рядом в двух файлах.
#include <windows.h>

#ifdef __arm64ec__
#define MESA L"okno_gl_x64.dll"
#else
#define MESA L"okno_gl_arm64.dll"
#endif
#define LIST(X) X(DrvCopyContext) X(DrvCreateContext) X(DrvCreateLayerContext) X(DrvDeleteContext) X(DrvDescribeLayerPlane) \
    X(DrvDescribePixelFormat) X(DrvGetLayerPaletteEntries) X(DrvGetProcAddress) X(DrvPresentBuffers) X(DrvRealizeLayerPalette) \
    X(DrvReleaseContext) X(DrvSetCallbackProcs) X(DrvSetContext) X(DrvSetLayerPaletteEntries) X(DrvSetPixelFormat) \
    X(DrvShareLists) X(DrvSwapBuffers) X(DrvSwapLayerBuffers) X(DrvValidateVersion)

typedef UINT_PTR W;
typedef W (*Call)(W, W, W, W, W);
#define NAME(f) i_##f,
enum { LIST(NAME) count };
#define TEXT_OF(f) #f,
static const char *const names[] = { LIST(TEXT_OF) };
static Call calls[count];
static INIT_ONCE once = INIT_ONCE_STATIC_INIT;
static HMODULE self;

static BOOL CALLBACK load(PINIT_ONCE o, void *p, void **c) {
    WCHAR path[MAX_PATH + 32];
    DWORD n = GetModuleFileNameW(self, path, MAX_PATH);
    if (!n || n >= MAX_PATH) return TRUE;
    while (n && path[n - 1] != L'\\') n--;
    lstrcpyW(path + n, MESA);
    HMODULE mesa = LoadLibraryExW(path, NULL, LOAD_WITH_ALTERED_SEARCH_PATH);
    if (mesa) for (int i = 0; i < count; i++) calls[i] = (Call)(void *)GetProcAddress(mesa, names[i]);
    return TRUE;
}
static W call(int i, W a, W b, W c, W d, W e) {
    InitOnceExecuteOnce(&once, load, NULL, NULL);
    return calls[i] ? calls[i](a, b, c, d, e) : 0;
}
// У функций драйвера не больше пяти параметров, все целые или указатели.
#define EXPORT(f) __declspec(dllexport) W f(W a, W b, W c, W d, W e) { return call(i_##f, a, b, c, d, e); }
LIST(EXPORT)

BOOL WINAPI DllMain(HINSTANCE module, DWORD reason, void *reserved) {
    if (reason == DLL_PROCESS_ATTACH) { self = module; DisableThreadLibraryCalls(module); }
    return TRUE;
}
