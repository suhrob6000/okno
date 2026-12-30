# Открывает и закрывает окна Проводника, считает надписи в них.
Add-Type -ReferencedAssemblies System.Drawing @'
using System; using System.Text; using System.Drawing; using System.Collections.Generic; using System.Runtime.InteropServices;
public class X {
 public delegate bool P(IntPtr h, IntPtr l);
 public struct R { public int L,T,Ri,B; }
 [DllImport("user32")] static extern bool EnumWindows(P p, IntPtr l);
 [DllImport("user32")] static extern bool IsWindowVisible(IntPtr h);
 [DllImport("user32")] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
 [DllImport("user32")] public static extern bool GetWindowRect(IntPtr h, out R r);
 [DllImport("user32")] public static extern bool SetWindowPos(IntPtr h, IntPtr a, int x,int y,int w,int t,uint f);
 [DllImport("user32")] public static extern bool PostMessage(IntPtr h,uint m,IntPtr w,IntPtr l);
 [DllImport("user32")] public static extern IntPtr SendMessage(IntPtr h,uint m,IntPtr w,IntPtr l);
 [DllImport("user32")] public static extern bool ShowWindow(IntPtr h,int c);
 [DllImport("user32")] public static extern bool SetForegroundWindow(IntPtr h);
 [DllImport("user32")] public static extern bool SetProcessDPIAware();
 public static List<IntPtr> All(){ var a=new List<IntPtr>(); EnumWindows((h,l)=>{ var s=new StringBuilder(64); GetClassName(h,s,64); if(s.ToString()=="CabinetWClass"&&IsWindowVisible(h)) a.Add(h); return true;},IntPtr.Zero); return a; }
 static int Ink(Bitmap b,int x,int y,int w,int t){ int n=0; for(int j=y;j<Math.Min(b.Height,y+t);j++) for(int i=x+1;i<Math.Min(b.Width,x+w);i++) if(Math.Abs(b.GetPixel(i,j).G-b.GetPixel(i-1,j).G)>40) n++; return n; }
 public static int[] Look(IntPtr h){ R r; GetWindowRect(h,out r); using(var b=new Bitmap(Math.Max(50,r.Ri-r.L),140)) { using(var g=Graphics.FromImage(b)) g.CopyFromScreen(r.L,r.T,0,0,b.Size); return new int[]{Ink(b,14,10,250,30),Ink(b,14,48,400,28),Ink(b,14,92,300,32)}; } }
 public static void Size(IntPtr h,int dw,int dh){ R r; GetWindowRect(h,out r); SetWindowPos(h,IntPtr.Zero,0,0,r.Ri-r.L+dw,r.B-r.T+dh,0x0002|0x0004|0x0010); }
}
'@
[void][X]::SetProcessDPIAware()
function Send($n,$t){ try{ Invoke-RestMethod "http://10.0.2.2:47990/$n" -Method Post -Body ($t -join "`n") | Out-Null }catch{} }
function CloseAll { foreach($h in [X]::All()){ [void][X]::PostMessage($h,0x10,0,0) }; Start-Sleep -Milliseconds 900 }
$dirs='C:\Windows','C:\Program Files','C:\Users','C:\ProgramData'
function OpenOne($i){ Start-Process explorer.exe $dirs[$i%4]; for($k=0;$k -lt 40;$k++){ Start-Sleep -Milliseconds 100; $a=[X]::All(); if($a.Count){ break } }; if($a.Count){ [void][X]::SetWindowPos($a[0],[IntPtr](-1),0,0,0,0,0x13) }; Start-Sleep -Milliseconds 2500; if($a.Count){$a[0]}else{[IntPtr]::Zero} }
function Bad($v){ ($v[0] -lt 300) -or ($v[1] -lt 600) -or ($v[2] -lt 440) }
