param($name='speed',$sec=8)
. $PSScriptRoot\windows.ps1
Add-Type -ReferencedAssemblies System.Windows.Forms,System.Drawing @'
using System; using System.Diagnostics; using System.Drawing; using System.Windows.Forms; using System.Runtime.InteropServices;
public class G {
 [DllImport("dwmapi")] public static extern int DwmFlush();
 [DllImport("kernel32")] static extern bool GetSystemTimes(out long i,out long k,out long u);
 [StructLayout(LayoutKind.Sequential)] struct SD { public int W,H,Rn,Rd,Fmt,Sl,Sc,Sm,Sq,Use,Cnt; public IntPtr Hwnd; public int Win,Eff,Fl; }
 [DllImport("d3d11")] static extern int D3D11CreateDeviceAndSwapChain(IntPtr a,int t,IntPtr s,uint f,IntPtr l,uint n,uint v,ref SD d,out IntPtr sc,out IntPtr dev,out int fl,out IntPtr ctx);
 delegate int GetBuf(IntPtr s,uint i,ref Guid g,out IntPtr r); delegate int Rtv(IntPtr d,IntPtr r,IntPtr z,out IntPtr v);
 delegate void Clear(IntPtr c,IntPtr v,float[] k); delegate int Present(IntPtr s,uint i,uint f); delegate uint Rel(IntPtr p);
 static T F<T>(IntPtr o,int n){ return (T)(object)Marshal.GetDelegateForFunctionPointer(Marshal.ReadIntPtr(Marshal.ReadIntPtr(o),n*IntPtr.Size),typeof(T)); }
 static double[] cpu0(){ long i,k,u; GetSystemTimes(out i,out k,out u); return new double[]{i,k+u}; }
 static string Cpu(double[] a){ var b=cpu0(); return (100*(1-(b[0]-a[0])/(b[1]-a[1]))).ToString("0"); }
 static Form Win(int w,int h){ var f=new Form{FormBorderStyle=FormBorderStyle.None,StartPosition=FormStartPosition.Manual,Left=100,Top=80,Width=w,Height=h,TopMost=true,ShowInTaskbar=false,BackColor=Color.SteelBlue}; f.Show(); Application.DoEvents(); return f; }
 static string Stat(System.Collections.Generic.List<double> t,Stopwatch s,double[] c){ var d=new System.Collections.Generic.List<double>(); for(int i=1;i<t.Count;i++) d.Add(t[i]-t[i-1]); d.Sort(); return string.Format("{0:0.0} fps, median {1:0.0} ms, p99 {2:0.0} ms, guest cpu {3}%",t.Count/s.Elapsed.TotalSeconds,d[d.Count/2],d[d.Count*99/100],Cpu(c)); }
 public static string Move(int sec){ using(var f=Win(500,350)){ var t=new System.Collections.Generic.List<double>(); var c=cpu0(); var s=Stopwatch.StartNew(); int n=0; while(s.Elapsed.TotalSeconds<sec){ n++; f.Left=100+(n*6)%600; Application.DoEvents(); DwmFlush(); t.Add(s.Elapsed.TotalMilliseconds);} return Stat(t,s,c); } }
 public static string Sparse(int sec){ using(var f=Win(500,350)){ var c=cpu0(); var s=Stopwatch.StartNew(); int n=0; while(s.Elapsed.TotalSeconds<sec){ n++; f.BackColor=n%2==0?Color.SteelBlue:Color.Orange; f.Refresh(); Application.DoEvents(); System.Threading.Thread.Sleep(147); } return n+" changes, guest cpu "+Cpu(c)+"%"; } }
 public static string Spin(int sec,uint sync){ using(var f=Win(800,500)){ var d=new SD{W=800,H=500,Fmt=87,Sm=1,Use=32,Cnt=2,Hwnd=f.Handle,Win=1,Eff=4,Rn=0,Rd=0}; IntPtr sc,dev,ctx; int fl; int r=D3D11CreateDeviceAndSwapChain(IntPtr.Zero,1,IntPtr.Zero,0,IntPtr.Zero,0,7,ref d,out sc,out dev,out fl,out ctx); if(r<0) return "create "+r.ToString("x");
  var g=new Guid("6f15aaf2-d208-4e89-9ab4-489535d34f9c"); IntPtr b,v; F<GetBuf>(sc,9)(sc,0,ref g,out b); F<Rtv>(dev,9)(dev,b,IntPtr.Zero,out v); var cl=F<Clear>(ctx,50); var pr=F<Present>(sc,8); var om=F<Om>(ctx,33);
  var t=new System.Collections.Generic.List<double>(); var c=cpu0(); var s=Stopwatch.StartNew(); int n=0; while(s.Elapsed.TotalSeconds<sec){ n++; om(ctx,1,new IntPtr[]{v},IntPtr.Zero); cl(ctx,v,new float[]{(n%60)/60f,.3f,.6f,1}); if(pr(sc,sync,0)<0) return "present"; t.Add(s.Elapsed.TotalMilliseconds); if(n%30==0) Application.DoEvents(); }
  string o=Stat(t,s,c); foreach(var p in new IntPtr[]{v,b,sc,ctx,dev}) F<Rel>(p,2)(p); return o; } }
 delegate void Om(IntPtr c,uint n,IntPtr[] v,IntPtr d);
}
'@
CloseAll; $o=@()
function Mark($t){ try{ Invoke-RestMethod "http://10.0.2.2:47990/mark" -Method Post -Body $t | Out-Null }catch{} }
$w=0; $c=[G]
Start-Sleep 3
Mark idle; Start-Sleep $sec
foreach($t in 'sparse','move','sync','free'){ Mark $t; $r=switch($t){ sparse{[G]::Sparse($sec)} move{[G]::Move($sec)} sync{[G]::Spin($sec,1)} free{[G]::Spin($sec,0)} }; $o+="$t : $r"; Send $name $o }
Mark end; $o+='end'; Send $name $o
