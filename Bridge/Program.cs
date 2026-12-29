// Optional author's workstation process. No sockets, script execution or unattended installation.
using System;
using System.IO;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Windows.Forms;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using SolidWorks.Interop.sldworks;
using System.Globalization;
using System.Text;
using System.Security.Cryptography;

static class AxisHost {
    static ISldWorks sw;
    static string session;
    static string protocol,outputFolder;
    static readonly Encoding Utf = new UTF8Encoding(false);
    static readonly Regex JobName = new Regex(@"^AX-[A-F0-9]{32}$");
    static readonly Regex PartName = new Regex(@"^P[0-9]{5}$");
    static void Require(bool test, string msg) { if(!test) throw new InvalidOperationException(msg); }
    static string Hash(string p) {
        using(var s=File.OpenRead(p)) using(var sha=SHA256.Create())return BitConverter.ToString(sha.ComputeHash(s)).Replace("-","").ToLowerInvariant();
    }
    static void WriteNew(string path,string value) {
        using(var f=new FileStream(path,FileMode.CreateNew,FileAccess.Write,FileShare.None))
        using(var stream=new StreamWriter(f,Utf)) stream.Write(value);
    }
    static void Plain(string path) {
        Require((File.GetAttributes(path)&FileAttributes.ReparsePoint)==0,"Links are not allowed");
    }
    static string Revision() {
        string r=sw.RevisionNumber();
        Require(Regex.IsMatch(r,@"^(32|33)(\.\d+){1,3}$"),"SOLIDWORKS 2024 or 2025 required");
        return r;
    }
    static int Bodies(ModelDoc2 doc) {
        Require(doc!=null && doc.GetType()==1,"Expected a part document");
        var array=(object[])((PartDoc)doc).GetBodies2(0,false);
        return array?.Length??0;
    }
    static void Save(ModelDoc2 d,string path) {
        Require(!File.Exists(path),"Existing target refused");
        d.ClearSelection2(true);
        d.ForceRebuild3(false);
        d.ViewZoomtofit2();
        int error=0,warn=0;
        Require(d.Extension.SaveAs3(path,0,1,null,null,ref error,ref warn) && error==0 && warn==0,"SaveAs3 status "+error+" warning "+warn);
        Require(File.Exists(path) && new FileInfo(path).Length>1024,"Missing output");
    }
    static ModelDoc2 Reopen(string p,int type) {
        int err=0,warn=0;
        ModelDoc2 d=sw.OpenDoc6(p,type,1|2,"",ref err,ref warn);
        Require(d!=null && err==0 && warn==0 && d.GetType()==type,"Native readback failed "+err+" / "+warn);
        Require(string.Equals(Path.GetFullPath(p),Path.GetFullPath(d.GetPathName()),StringComparison.OrdinalIgnoreCase),"Wrong file opened");
        return d;
    }
    static void ConvertOne(string src,string dst,int count) {
        int er=0;
        object data=sw.GetImportFileData(src);
        if(data is ImportStepData step)step.MapConfigurationData=false;
        var doc=sw.LoadFile4(src,"r",data,ref er);
        Require(doc!=null && er==0 && Bodies(doc)==count,"STEP solid count mismatch or import error "+er);
        Save(doc,dst);
        sw.CloseDoc(doc.GetTitle());
        var read=Reopen(dst,1);
        Require(Bodies(read)==count,"Native part count mismatch");
        sw.CloseDoc(read.GetTitle());
    }
    static void CheckAssembly(ModelDoc2 doc,List<string> names,bool fix) {
        var assembly=(AssemblyDoc)doc;
        var parts=(object[])assembly.GetComponents(true);
        var pending=new HashSet<string>(names,StringComparer.OrdinalIgnoreCase);
        Require(parts!=null && parts.Length==names.Count,"Unexpected assembly instance count");
        foreach(Component2 c in parts) {
            Require(c!=null && !c.IsSuppressed() && pending.Remove(c.GetPathName()),"Missing assembly reference");
            var pose=(double[])c.Transform2.ArrayData;
            for(int j=0;j<13;j++)Require(Math.Abs(pose[j]-((j==0||j==4||j==8||j==12)?1:0))<5E-7,"Placement mismatch");
            if(fix && !c.IsFixed()) {
                Require(c.Select4(false,null,false),"Selection failed");
                assembly.FixComponent();doc.ClearSelection2(true);
            }
            Require(c.IsFixed(),"Fixed component verification failed");
        }
        Require(pending.Count==0,"Incomplete assembly");
    }
    static void Assemble(List<string> paths,string file){
        string template=sw.GetUserPreferenceStringValue(9);
        Require(File.Exists(template),"Please select a default assembly template in SOLIDWORKS");
        var doc=(ModelDoc2)sw.NewDocument(template,0,0,0);
        Require(doc!=null && doc.GetType()==2,"Assembly template failed");
        double[] trans=new double[16*paths.Count];
        for(int i=0;i<paths.Count;i++)foreach(int k in new int[]{0,4,8,12})trans[16*i+k]=1;
        ((AssemblyDoc)doc).AddComponents3(paths.ToArray(),trans,Enumerable.Repeat("",paths.Count).ToArray());
        CheckAssembly(doc,paths,true);Save(doc,file);sw.CloseDoc(doc.GetTitle());
        CheckAssembly(doc=Reopen(file,2),paths,false);sw.CloseDoc(doc.GetTitle());
    }
    // Only consume a request committed last by the local Mac application, in a user-chosen private directory.
    static void ProcessJob(string dir, bool offline=false) {
        Plain(dir);
        Require(offline || JobName.IsMatch(Path.GetFileName(dir)),"Bad job ID");
        string manifest=Path.Combine(dir,offline?"AxisConvert.txt":"ready.txt");Plain(manifest);
        Require(new FileInfo(manifest).Length<1500000,"Oversized manifest");
        string[] rows=File.ReadAllLines(manifest);
        string prefix=offline ? "AXIS-OFFLINE 1" : protocol+" "+session;
        Require(rows.Length>=2 && rows.Length<=5001 && (rows[0]==prefix+" PART"||rows[0]==prefix+" ASSEMBLY"),"Session or document type mismatch");
        Require(!File.Exists(Path.Combine(dir,"complete.txt")),"This job has already been converted.");
        bool assy=rows[0].EndsWith(" ASSEMBLY");
        Require(assy || rows.Length==2,"Multiple parts in one part job");
        for(int i=1;i<rows.Length;i++){
            string[] v=rows[i].Split('\t');
            Require(v.Length==3 && PartName.IsMatch(v[0]) && v[0]=="P"+i.ToString("D5"),"Invalid name");
            string src=Path.Combine(dir,v[0]+".STEP");Plain(src);
            Require(int.TryParse(v[1],out int n)&&n>0&&n<=15000,"Unexpected body count");
            Require(new FileInfo(src).Length<512L*1024*1024 && Hash(src)==v[2],"Source digest mismatch");
        }
        string rev=Revision();
        Require(sw.GetDocumentCount()==0,"Close all user documents on this dedicated workstation first.");
        string folder=Path.Combine(dir,outputFolder);Require(!Directory.Exists(folder),"No overwrites");
        Directory.CreateDirectory(folder);Plain(folder);
        bool link=sw.GetUserPreferenceToggle(691),split=sw.GetUserPreferenceToggle(220);
        var built=new List<string>();
        try{
            sw.SetUserPreferenceToggle(691,false);sw.SetUserPreferenceToggle(220,false);
            Require(!sw.GetUserPreferenceToggle(691)&&!sw.GetUserPreferenceToggle(220),"Import settings unavailable");
            for(int i=1;i<rows.Length;i++){
                string[] v=rows[i].Split('\t');string path=Path.Combine(folder,v[0]+".SLDPRT");
                ConvertOne(Path.Combine(dir,v[0]+".STEP"),path,int.Parse(v[1]));built.Add(path);
            }
            if(assy) {
                string model=Path.Combine(folder,"Axis_Set.SLDASM");Assemble(built,model);built.Add(model);
            }
        }finally{
            sw.SetUserPreferenceToggle(220,split);sw.SetUserPreferenceToggle(691,link);
        }
        Require(Revision()==rev&&sw.GetUserPreferenceToggle(691)==link&&sw.GetUserPreferenceToggle(220)==split,"Check SOLIDWORKS preferences");
        // The Mac must never read a partially written receipt.
        string pending=Path.Combine(dir,"complete.tmp");
        WriteNew(pending,protocol+" "+rev+" "+session+"\n"+string.Join("\n",built.Select(p=>Path.GetFileName(p)+"\t"+Hash(p))));
        File.Move(pending,Path.Combine(dir,"complete.txt"));
    }
    [STAThread] static int Main(string[] args) {
        try{
            CultureInfo.CurrentCulture=CultureInfo.InvariantCulture;
            sw=(ISldWorks)Marshal.GetActiveObject("SldWorks.Application");
            string rev=Revision();
            protocol=rev.StartsWith("33.",StringComparison.Ordinal) ? "AXIS25":"AXIS24";
            outputFolder=protocol=="AXIS25" ? "Native2025":"Native2024";
            Require(sw.GetDocumentCount()==0,"Start with a clean SOLIDWORKS 2024 or 2025 session.");
            // A drag-and-drop conversion never starts a watcher. The user must
            // explicitly approve this folder on the Windows workstation.
            if(args.Length!=0){
                Require(args.Length==1 && Directory.Exists(args[0]),"Drop one AxisCAD conversion folder onto the application.");
                string dir=Path.GetFullPath(args[0]);
                Require(File.Exists(Path.Combine(dir,"AxisConvert.txt")),"Missing AxisConvert.txt");
                if(MessageBox.Show("Convert only your own trusted STEP files in this folder?\n"+dir+"\n\nSOLIDWORKS import settings are temporarily changed and restored after conversion.",
                    "AxisCAD | SOLIDWORKS "+rev,MessageBoxButtons.OKCancel,MessageBoxIcon.Question,MessageBoxDefaultButton.Button2)!=DialogResult.OK)return 0;
                session=Guid.NewGuid().ToString("N");
                ProcessJob(dir,true);
                MessageBox.Show("Saved and checked in SOLIDWORKS. Keep all files together.\n"+Path.Combine(dir,outputFolder),"AxisCAD");
                return 0;
            }
            using(var d=new FolderBrowserDialog {Description="Choose an EMPTY private folder on your own Mac / Windows shared disk. No internet or network service."}){
                if(d.ShowDialog()!=DialogResult.OK)return 0;
                string root=d.SelectedPath;Plain(root);
                Require(!Directory.EnumerateFileSystemEntries(root).Any(),"Use a new empty folder.");
                if(MessageBox.Show("Process STEP files from your private AxisCAD session in "+root+"? Keep other SOLIDWORKS documents closed. Import settings are restored after each job. Close the console to finish when idle.","AxisCAD | SOLIDWORKS "+rev,MessageBoxButtons.OKCancel)!=DialogResult.OK)return 0;
                session=Guid.NewGuid().ToString("N");
                string marker=Path.Combine(root,"AxisHost.txt");
                WriteNew(marker,protocol+" "+rev+" "+session);
                Console.WriteLine("Listening on private folder {0}. Press Q to stop when idle.",root);
                while(true){
                    if(Console.KeyAvailable && Console.ReadKey(true).Key==ConsoleKey.Q)break;
                    Revision(); File.SetLastWriteTimeUtc(marker,DateTime.UtcNow);
                    foreach(string folder in Directory.GetDirectories(root,"AX-*")){
                        if(!JobName.IsMatch(Path.GetFileName(folder))||!File.Exists(Path.Combine(folder,"ready.txt"))||File.Exists(Path.Combine(folder,"started.txt")))continue;
                        Plain(folder);WriteNew(Path.Combine(folder,"started.txt"),rev);
                        try{ProcessJob(folder);Console.WriteLine("Verified {0}",folder);}
                        catch(Exception err){
                            WriteNew(Path.Combine(folder,"failed.txt"),err.Message);Console.WriteLine("Stopped. Check open documents and settings.");
                            throw;
                        }
                    }
                    Thread.Sleep(700);
                }
                File.SetLastWriteTimeUtc(marker,DateTime.UtcNow.AddHours(-1));
            }
            return 0;
        }catch(Exception e){MessageBox.Show(e.Message+"\nRequires an active, licensed SOLIDWORKS 2024 or 2025 desktop session. No files were uploaded.","AxisCAD");return 1;}
    }
}
