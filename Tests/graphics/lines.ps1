# Запускать файлом из общей папки: powershell -ep bypass -File \\Mac\share\lines.ps1 (serve.py должен работать).
# Каркас, толстые и пунктирные линии в OpenGL и список видеокарт Vulkan: в программах x86, x64 и ARM64.
$code = @'
using System; using System.Text; using System.Drawing; using System.Drawing.Imaging; using System.Runtime.InteropServices; using System.Windows.Forms;
public static class Lines {
 const string G="opengl32";
 [DllImport("kernel32",CharSet=CharSet.Unicode,SetLastError=true)] static extern IntPtr LoadLibrary(string n);
 [DllImport("kernel32",CharSet=CharSet.Ansi)] static extern IntPtr GetProcAddress(IntPtr m,string n);
 [DllImport("user32")] static extern IntPtr GetDC(IntPtr h);
 [StructLayout(LayoutKind.Sequential,Pack=1)] struct PFD { public short size,ver; public int flags; public byte type,color,a1,a2,a3,a4,a5,a6,a7,a8,a9,b1,b2,b3,b4,depth,stencil,aux,layer,res; public int m1,m2,m3; }
 [DllImport("gdi32")] static extern int ChoosePixelFormat(IntPtr d,ref PFD p); [DllImport("gdi32")] static extern bool SetPixelFormat(IntPtr d,int i,ref PFD p);
 [DllImport(G)] static extern IntPtr wglCreateContext(IntPtr d); [DllImport(G)] static extern bool wglMakeCurrent(IntPtr d,IntPtr c); [DllImport(G)] static extern IntPtr glGetString(int n);
 [DllImport("gdi32")] static extern bool SwapBuffers(IntPtr d);
 [DllImport(G)] static extern void glBegin(int m); [DllImport(G)] static extern void glEnd(); [DllImport(G)] static extern void glVertex2f(float x,float y); [DllImport(G)] static extern void glColor3f(float r,float g,float b);
 [DllImport(G)] static extern void glClear(int m); [DllImport(G)] static extern void glOrtho(double l,double r,double b,double t,double n,double f); [DllImport(G)] static extern void glViewport(int x,int y,int w,int h);
 [DllImport(G)] static extern void glEnable(int c); [DllImport(G)] static extern void glDisable(int c); [DllImport(G)] static extern void glPolygonMode(int f,int m); [DllImport(G)] static extern void glLineWidth(float w); [DllImport(G)] static extern void glLineStipple(int f,ushort p);
 [DllImport(G)] static extern void glReadPixels(int x,int y,int w,int h,int f,int t,byte[] d); [DllImport(G)] static extern int glGetError(); [DllImport(G)] static extern void glGetFloatv(int n,float[] v);
 [DllImport(G)] static extern int glGenLists(int n); [DllImport(G)] static extern void glNewList(int l,int m); [DllImport(G)] static extern void glEndList(); [DllImport(G)] static extern void glCallList(int l);
 const int N=300; static byte[] px=new byte[N*N*4]; static StringBuilder o=new StringBuilder();
 static bool On(int x,int y){ return px[(y*N+x)*4]>100; }
 static int Col(int x,int a,int b){ int n=0; for(int y=a;y<b;y++) if(On(x,y)) n++; return n; }
 static int Row(int y,int a,int b){ int n=0; for(int x=a;x<b;x++) if(On(x,y)) n++; return n; }
 static int All(){ int n=0; for(int y=0;y<N;y++) n+=Row(y,0,N); return n; }
 static string Runs(int y,int a,int b){ var s=new StringBuilder(); int c=0; bool v=On(a,y); for(int x=a;x<b;x++){ if(On(x,y)!=v){ s.Append(v?"+":"-").Append(c).Append(' '); c=0; v=!v; } c++; } return s.Append(v?"+":"-").Append(c).ToString(); }
 static void Seg(float a,float b,float c,float d){ glBegin(1); glVertex2f(a,b); glVertex2f(c,d); glEnd(); }
 static void Tri(){ glBegin(4); glVertex2f(20.5f,20.5f); glVertex2f(270.5f,20.5f); glVertex2f(20.5f,270.5f); glEnd(); }
 static void Draw(Action f){ glClear(0x4000); f(); glReadPixels(0,0,N,N,0x1908,0x1401,px); }
 static void Check(string n,bool ok,string v){ o.AppendLine((ok?"да  ":"НЕТ ")+n+": "+v); }
 [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate IntPtr Gipa(IntPtr i,[MarshalAs(UnmanagedType.LPStr)]string n);
 [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int CreateI(IntPtr ci,IntPtr al,out IntPtr inst);
 [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate int EnumP(IntPtr i,ref uint n,IntPtr[] p);
 [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate void Props(IntPtr p,IntPtr o);
 static T P<T>(IntPtr p){ return (T)(object)Marshal.GetDelegateForFunctionPointer(p,typeof(T)); }
 static void Vk(){ IntPtr m=LoadLibrary("vulkan-1.dll"); if(m==IntPtr.Zero){ Check("Vulkan",false,"нет vulkan-1.dll "+Marshal.GetLastWin32Error()); return; }
  var g=P<Gipa>(GetProcAddress(m,"vkGetInstanceProcAddr")); IntPtr ci=Marshal.AllocHGlobal(64),inst; for(int i=0;i<64;i++) Marshal.WriteByte(ci,i,0); Marshal.WriteInt32(ci,1);
  int r=P<CreateI>(g(IntPtr.Zero,"vkCreateInstance"))(ci,IntPtr.Zero,out inst); if(r!=0){ Check("Vulkan",false,"vkCreateInstance "+r); return; }
  uint n=0; var e=P<EnumP>(g(inst,"vkEnumeratePhysicalDevices")); r=e(inst,ref n,null); var a=new IntPtr[n]; e(inst,ref n,a); string s="видеокарт "+n+" ("+r+")"; IntPtr b=Marshal.AllocHGlobal(4096);
  int fill=0; for(int i=0;i<n;i++){ P<Props>(g(inst,"vkGetPhysicalDeviceProperties"))(a[i],b); s+=" | "+Marshal.PtrToStringAnsi(IntPtr.Add(b,20)); P<Props>(g(inst,"vkGetPhysicalDeviceFeatures"))(a[i],b); fill+=Marshal.ReadInt32(b,13*4); }
  Check("Vulkan",n>0,s); Check("Каркас в Vulkan",fill>0,"fillModeNonSolid "+fill); }
 [DllImport("ucrtbase",CallingConvention=CallingConvention.Cdecl,CharSet=CharSet.Ansi)] static extern IntPtr setlocale(int c,string n);
 [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate uint Make(uint t); [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate uint New(); [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate void Use(uint x);
 [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate void Attach(uint p,uint s); [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate void Source(uint s,int n,string[] t,IntPtr l);
 [DllImport("opengl32",CharSet=CharSet.Ansi)] static extern IntPtr wglGetProcAddress(string n);
 [STAThread] public static void Main(string[] args){ string name=args[0];
  try { o.AppendLine(name+", разрядность "+IntPtr.Size*8); Vk(); LoadLibrary("opengl32.dll");
   using(var w=new Form{ClientSize=new Size(N,N),StartPosition=FormStartPosition.CenterScreen,TopMost=true,FormBorderStyle=FormBorderStyle.None}){ w.Show(); Application.DoEvents(); IntPtr d=GetDC(w.Handle);
    var p=new PFD{size=40,ver=1,flags=0x25,color=32,depth=24}; int i=ChoosePixelFormat(d,ref p); SetPixelFormat(d,i,ref p); wglMakeCurrent(d,wglCreateContext(d));
    string card=Marshal.PtrToStringAnsi(glGetString(0x1F01)); Check("OpenGL",card!=null&&card.Contains("zink"),card+" "+Marshal.PtrToStringAnsi(glGetString(0x1F02)));
    var lw=new float[2]; glGetFloatv(0x0B22,lw); o.AppendLine("ширина линий "+lw[0]+"…"+lw[1]);
    glViewport(0,0,N,N); glOrtho(0,N,0,N,-1,1); glColor3f(1,1,1);
    Draw(Tri); int full=All(); Check("Заливка",full>30000,""+full);
    glPolygonMode(0x408,0x1B01); Draw(Tri); int wire=All(); Check("Каркас",wire>500&&wire<1200&&!On(60,60),""+wire); 
    glEnable(0x0B44); Draw(Tri); int front=All(); Draw(()=>{ glBegin(4); glVertex2f(20.5f,20.5f); glVertex2f(20.5f,270.5f); glVertex2f(270.5f,20.5f); glEnd(); }); Check("Каркас с отсечением",front>500&&All()==0,front+" и "+All()); glDisable(0x0B44);
    glPolygonMode(0x408,0x1B02);
    foreach(int t in new[]{1,2,3,5,8}){ glLineWidth(t); Draw(()=>{ Seg(20,150.5f,280,150.5f); }); int h=Col(150,0,N),a=All(); Draw(()=>{ Seg(150.5f,20,150.5f,280); }); int v=Row(150,0,N); Draw(()=>{ Seg(20,20,280,200); }); int x=Col(150,0,N); Check("Толщина "+t,h==t&&v==t&&Math.Abs(x-t)<=1+t/3,"гор. "+h+", верт. "+v+", накл. "+x+", всего "+a); }
    int list=glGenLists(1); glNewList(list,0x1300); Seg(20,150.5f,280,150.5f); glEndList(); glLineWidth(4); Draw(()=>glCallList(list)); Check("Толщина в списке",Col(150,0,N)==4,""+Col(150,0,N));
    glPolygonMode(0x408,0x1B01); glLineWidth(3); Draw(Tri); Check("Толстый каркас",All()>wire*2,""+All()); glPolygonMode(0x408,0x1B02); glLineWidth(1);
    glEnable(0x0B24); glLineStipple(1,0x00FF); Draw(()=>Seg(20,150.5f,276,150.5f)); int s1=All(); string r1=Runs(150,20,276); Check("Пунктир",s1>=120&&s1<=136,s1+": "+r1);
    glLineStipple(3,0x5555); Draw(()=>Seg(20,150.5f,276,150.5f)); Check("Пунктир крупнее",Math.Abs(All()-128)<=6,All()+": "+Runs(150,20,60));
    glLineStipple(2,0x0F0F); glLineWidth(4); Draw(()=>Seg(20,150.5f,276,150.5f)); Check("Толстый пунктир",Math.Abs(All()-512)<=40,""+All());
    glLineWidth(1); Draw(Tri); Check("Заливка при включённом пунктире",All()==full,""+All());
    glDisable(0x0B24); Draw(()=>Seg(20,150.5f,276,150.5f)); Check("Сплошная после пунктира",All()==256,""+All());
    // Программа может включить русский формат чисел: «0.5» в шейдере не должно стать нулём.
    setlocale(0,"ru-RU"); uint sh=P<Make>(wglGetProcAddress("glCreateShader"))(0x8B30); P<Source>(wglGetProcAddress("glShaderSource"))(sh,1,new[]{"void main(){gl_FragColor=vec4(0.5,0.25,1.0,1.0);}"},IntPtr.Zero); P<Use>(wglGetProcAddress("glCompileShader"))(sh);
    uint pr=P<New>(wglGetProcAddress("glCreateProgram"))(); P<Attach>(wglGetProcAddress("glAttachShader"))(pr,sh); P<Use>(wglGetProcAddress("glLinkProgram"))(pr); P<Use>(wglGetProcAddress("glUseProgram"))(pr); Draw(Tri); P<Use>(wglGetProcAddress("glUseProgram"))(0); setlocale(0,"C");
    int at=(60*N+60)*4; Check("Дробные числа в шейдере",Math.Abs(px[at]-128)<=1&&Math.Abs(px[at+1]-64)<=1&&px[at+2]==255,px[at]+" "+px[at+1]+" "+px[at+2]);
    Draw(()=>{ glPolygonMode(0x408,0x1B01); Tri(); glPolygonMode(0x408,0x1B02); glLineWidth(6); Seg(100,280,290,200); glLineWidth(1); glEnable(0x0B24); glLineStipple(2,0x00FF); Seg(100,250,290,170); glLineWidth(4); Seg(60,60,290,150); glDisable(0x0B24); glLineWidth(1); });
    var bmp=new Bitmap(N,N); for(int y=0;y<N;y++) for(int x=0;x<N;x++){ int k=(y*N+x)*4; bmp.SetPixel(x,N-1-y,Color.FromArgb(px[k],px[k+1],px[k+2])); } using(var ms=new System.IO.MemoryStream()){ bmp.Save(ms,ImageFormat.Png); Send(name+"-картинка",Convert.ToBase64String(ms.ToArray())); }
    SwapBuffers(d); Check("Ошибки OpenGL",glGetError()==0,"0"); }
  } catch(Exception e){ o.AppendLine("НЕТ ошибка: "+e); } o.AppendLine("конец"); Send(name,o.ToString()); }
 static void Send(string n,string t){ using(var c=new System.Net.WebClient{Encoding=Encoding.UTF8}) c.UploadString("http://10.0.2.2:47990/"+n,t); }
}
'@
[void](New-Item -ItemType Directory -Force "$env:TEMP\okno-lines")
foreach ($cpu in 'x86', 'x64', 'anycpu') {
    $name = "lines-$cpu"; $exe = "$env:TEMP\okno-lines\$name-$PID.exe"
    $options = New-Object System.CodeDom.Compiler.CompilerParameters
    $options.GenerateExecutable = $true; $options.OutputAssembly = $exe; $options.CompilerOptions = "/platform:$cpu /target:winexe"
    [void]$options.ReferencedAssemblies.AddRange(@('System.dll', 'System.Drawing.dll', 'System.Windows.Forms.dll'))
    $result = (New-Object Microsoft.CSharp.CSharpCodeProvider).CompileAssemblyFromSource($options, $code)
    if ($result.Errors.Count) { Invoke-RestMethod "http://10.0.2.2:47990/$name" -Method Post -Body ($result.Errors | Out-String); continue }
    $process = Start-Process $exe $name -PassThru
    if (-not $process.WaitForExit(60000)) { $process.Kill(); Invoke-RestMethod "http://10.0.2.2:47990/$name" -Method Post -Body 'НЕТ: зависла' }
    elseif ($process.ExitCode) { Invoke-RestMethod "http://10.0.2.2:47990/$name-код" -Method Post -Body "$($process.ExitCode)" }
}
