/* Ровно то, без чего Venus не собирается: пакет Microsoft WDK для сборки не нужен.
 * Остальное — открытые заголовки libdxg (MIT), их готовит build-graphics.sh.
 * Обратные вызовы D3D (ddicb) в 32-битной сборке никто не передаёт: Direct3D для 32-битных программ
 * идёт через neptune_umd_x86.dll. Поэтому у типов ниже верны имена полей, но не раскладка в памяти. */
#pragma once
#include <windows.h>
#include <winternl.h>
typedef void D3DKMT_DISPLAYPORT_OPERATION_HEADER;
#include <d3dkmthk.h>

typedef struct { D3DKMT_HANDLE handle; } D3D10DDI_HKMRESOURCE;
typedef struct { void *handle; } D3D10DDI_HRTCORELAYER;
typedef struct D3D11DDI_CORELAYER_DEVICECALLBACKS D3D11DDI_CORELAYER_DEVICECALLBACKS;
typedef struct DXGI_DDI_BASE_CALLBACKS DXGI_DDI_BASE_CALLBACKS;
typedef struct D3D10DDIARG_CREATERESOURCE D3D10DDIARG_CREATERESOURCE;
typedef struct { D3DDDI_OPENALLOCATIONINFO *pOpenAllocationInfo; D3D10DDI_HKMRESOURCE hKMResource; } D3D10DDIARG_OPENRESOURCE;

typedef struct { void *pPrivateDriverData; UINT PrivateDriverDataSize; } D3DDDICB_QUERYADAPTERINFO;
typedef struct { HRESULT (*pfnQueryAdapterInfoCb)(HANDLE, const D3DDDICB_QUERYADAPTERINFO *); } D3DDDI_ADAPTERCALLBACKS;

typedef struct {
    HANDLE hContext;
    void *pCommandBuffer; UINT CommandBufferSize;
    D3DDDI_ALLOCATIONLIST *pAllocationList; UINT AllocationListSize;
    D3DDDI_PATCHLOCATIONLIST *pPatchLocationList; UINT PatchLocationListSize;
} D3DDDICB_CREATECONTEXT;
typedef struct { HANDLE hContext; } D3DDDICB_DESTROYCONTEXT;
typedef struct {
    HANDLE hContext;
    UINT CommandOffset, CommandLength, NumAllocations, NumPatchLocations;
    void *pPrivateDriverData; UINT PrivateDriverDataSize;
    void *pNewCommandBuffer; UINT NewCommandBufferSize;
    D3DDDI_ALLOCATIONLIST *pNewAllocationList; UINT NewAllocationListSize;
    D3DDDI_PATCHLOCATIONLIST *pNewPatchLocationList; UINT NewPatchLocationListSize;
} D3DDDICB_RENDER;
typedef struct {
    HANDLE hContext;
    UINT ObjectCount, BroadcastContextCount;
    D3DDDICB_SIGNALFLAGS Flags;
    HANDLE CpuEventHandle;
} D3DDDICB_SIGNALSYNCHRONIZATIONOBJECT2;
typedef struct { HANDLE hDevice; void *pPrivateDriverData; UINT PrivateDriverDataSize; HANDLE hContext; } D3DDDICB_ESCAPE;
typedef struct {
    void *pPrivateDriverData; UINT PrivateDriverDataSize;
    HANDLE hResource; D3DKMT_HANDLE hKMResource;
    UINT NumAllocations; D3DDDI_ALLOCATIONINFO *pAllocationInfo;
} D3DDDICB_ALLOCATE;
typedef struct { HANDLE hResource; UINT NumAllocations; const D3DKMT_HANDLE *HandleList; } D3DDDICB_DEALLOCATE;
typedef struct { D3DKMT_HANDLE hAllocation; D3DDDICB_LOCKFLAGS Flags; void *pData; } D3DDDICB_LOCK;
typedef struct { UINT NumAllocations; const D3DKMT_HANDLE *phAllocations; } D3DDDICB_UNLOCK;
typedef struct {
    HRESULT (*pfnCreateContextCb)(HANDLE, D3DDDICB_CREATECONTEXT *);
    HRESULT (*pfnDestroyContextCb)(HANDLE, const D3DDDICB_DESTROYCONTEXT *);
    HRESULT (*pfnRenderCb)(HANDLE, D3DDDICB_RENDER *);
    HRESULT (*pfnSignalSynchronizationObject2Cb)(HANDLE, const D3DDDICB_SIGNALSYNCHRONIZATIONOBJECT2 *);
    HRESULT (*pfnEscapeCb)(HANDLE, const D3DDDICB_ESCAPE *);
    HRESULT (*pfnAllocateCb)(HANDLE, D3DDDICB_ALLOCATE *);
    HRESULT (*pfnDeallocateCb)(HANDLE, const D3DDDICB_DEALLOCATE *);
    HRESULT (*pfnLockCb)(HANDLE, D3DDDICB_LOCK *);
    HRESULT (*pfnUnlockCb)(HANDLE, const D3DDDICB_UNLOCK *);
} D3DDDI_DEVICECALLBACKS;
