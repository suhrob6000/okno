param($name='api',$n=0)
Add-Type -ReferencedAssemblies System.Windows.Forms,System.Drawing @'
using System; using System.Text; using System.Runtime.InteropServices; using System.Windows.Forms;
public class A {
 [DllImport("kernel32",CharSet=CharSet.Unicode)] static extern IntPtr LoadLibraryEx(string n,IntPtr z,uint f);
 [DllImport("kernel32",CharSet=CharSet.Ansi)] static extern IntPtr GetProcAddress(IntPtr m,string n);
 [DllImport("d3d11")] static extern int D3D11CreateDevice(IntPtr a,int t,IntPtr s,uint f,IntPtr l,uint n,uint v,out IntPtr dev,out int fl,out IntPtr ctx);
 [DllImport("d3d12")] static extern int D3D12CreateDevice(IntPtr a,int fl,ref Guid g,out IntPtr dev);
 [DllImport("dxgi")] static extern int CreateDXGIFactory1(ref Guid g,out IntPtr f);
 [DllImport("user32")] static extern IntPtr GetDC(IntPtr h);
 [StructLayout(LayoutKind.Sequential,Pack=1)] struct PFD { public short size,ver; public int flags; public byte type,color,a1,a2,a3,a4,a5,a6,a7,a8,a9,b1,b2,b3,b4,depth,stencil,aux,layer,res; public int m1,m2,m3; }
 [DllImport("gdi32")] static extern int ChoosePixelFormat(IntPtr d,ref PFD p); [DllImport("gdi32")] static extern bool SetPixelFormat(IntPtr d,int i,ref PFD p);
 [DllImport("opengl32")] static extern IntPtr wglCreateContext(IntPtr d); [DllImport("opengl32")] static extern bool wglMakeCurrent(IntPtr d,IntPtr c); [DllImport("opengl32")] static extern IntPtr glGetString(int n);
 delegate int Enum1(IntPtr f,uint i,out IntPtr a); delegate int Desc1(IntPtr a,IntPtr d); delegate int Queue(IntPtr d,int[] desc,ref Guid g,out IntPtr q);
 [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate IntPtr Gipa(IntPtr i,[MarshalAs(UnmanagedType.LPStr)]string n);
 [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int CreateI(IntPtr ci,IntPtr al,out IntPtr inst);
 [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int EnumP(IntPtr i,ref uint n,IntPtr[] p);
 [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate void Props(IntPtr p,IntPtr o);
 [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int Neg(ref uint v);
 static T F<T>(IntPtr o,int n){ return P<T>(Marshal.ReadIntPtr(Marshal.ReadIntPtr(o),n*IntPtr.Size)); }
 static T P<T>(IntPtr p){ return (T)(object)Marshal.GetDelegateForFunctionPointer(p,typeof(T)); }
 public static string D11(){ IntPtr d,c; int fl; int r=D3D11CreateDevice(IntPtr.Zero,1,IntPtr.Zero,0,IntPtr.Zero,0,7,out d,out fl,out c); return "d3d11 hr "+r.ToString("x")+" level "+fl.ToString("x"); }
 public static string D12(){ var gf=new Guid("770aae78-f26f-4dba-a829-253c83d1b387"); IntPtr f; CreateDXGIFactory1(ref gf,out f); string o="";
  for(uint i=0;i<4;i++){ IntPtr a; if(F<Enum1>(f,12)(f,i,out a)<0) break; IntPtr b=Marshal.AllocHGlobal(400); F<Desc1>(a,10)(a,b); string n=Marshal.PtrToStringUni(b); var g=new Guid("189819f1-1db6-4b57-be54-1821339b85f7"); o+=" | "+n+":";
   foreach(int fl in new int[]{0xc100,0xc000,0xb100,0xb000}){ IntPtr d; int r=D3D12CreateDevice(a,fl,ref g,out d); if(r>=0){ var q=new Guid("0ec870a6-5d7e-4c22-8cfc-5baae07616ed"); IntPtr qq; int r2=F<Queue>(d,8)(d,new int[]{0,0,0,0},ref q,out qq); o+=" level "+fl.ToString("x")+" queue "+r2.ToString("x"); break; } o+=" "+fl.ToString("x")+"="+r.ToString("x"); } }
  return "d3d12"+o; }
 public static string Gl(){ LoadLibraryEx("opengl32.dll",IntPtr.Zero,0); using(var f=new Form()){ IntPtr d=GetDC(f.Handle); var p=new PFD{size=40,ver=1,flags=0x25,color=32,depth=24}; int i=ChoosePixelFormat(d,ref p); SetPixelFormat(d,i,ref p); IntPtr c=wglCreateContext(d); wglMakeCurrent(d,c); return "opengl "+Marshal.PtrToStringAnsi(glGetString(0x1F01))+" "+Marshal.PtrToStringAnsi(glGetString(0x1F02)); } }
 public static string Vk(string dll){ IntPtr m=LoadLibraryEx(dll,IntPtr.Zero,8); if(m==IntPtr.Zero) return "vulkan load error "+Marshal.GetLastWin32Error()+" "+dll; IntPtr ng=GetProcAddress(m,"vk_icdNegotiateLoaderICDInterfaceVersion"); uint v=5; if(ng!=IntPtr.Zero) P<Neg>(ng)(ref v);
  var g=P<Gipa>(GetProcAddress(m,"vk_icdGetInstanceProcAddr")); IntPtr ci=Marshal.AllocHGlobal(64); for(int i=0;i<64;i++) Marshal.WriteByte(ci,i,0); Marshal.WriteInt32(ci,1); IntPtr inst; int r=P<CreateI>(g(IntPtr.Zero,"vkCreateInstance"))(ci,IntPtr.Zero,out inst); if(r!=0) return "vulkan icd v"+v+" vkCreateInstance "+r;
  uint n=0; var e=P<EnumP>(g(inst,"vkEnumeratePhysicalDevices")); int r2=e(inst,ref n,null); string o="vulkan icd v"+v+" devices "+n+" ("+r2+")"; if(n>0){ var a=new IntPtr[n]; e(inst,ref n,a); IntPtr b=Marshal.AllocHGlobal(4096); P<Props>(g(inst,"vkGetPhysicalDeviceProperties"))(a[0],b); uint av=(uint)Marshal.ReadInt32(b); o+=" "+Marshal.PtrToStringAnsi(IntPtr.Add(b,20))+" api "+(av>>22)+"."+((av>>12)&1023); } return o; }
}
'@
$o=@("$name")
foreach($t in 'D11','Gl','D12'){ try{ $o+=[A]::$t() }catch{ $o+="$t error $($_.Exception.InnerException.Message)" }; Invoke-RestMethod "http://10.0.2.2:47990/$name" -Method Post -Body ($o -join "`n") | Out-Null }
$dll=Get-ChildItem C:\Windows\System32\DriverStore\FileRepository -Recurse -Filter vulkan_virtio_arm64.dll -ErrorAction SilentlyContinue | select -First 1
try{ $o+=[A]::Vk($dll.FullName) }catch{ $o+="vk error $($_.Exception.Message)" }
$o+="loader vulkan-1.dll: $(Test-Path C:\Windows\System32\vulkan-1.dll)"
$o+='end'; Invoke-RestMethod "http://10.0.2.2:47990/$name" -Method Post -Body ($o -join "`n") | Out-Null
