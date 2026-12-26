"""Try the installed Obsidian binary with a separate app-data folder and temporary vault.
Only the disposable plugin copy contains the test and it refuses any other vault.
"""
import json
import os
import plistlib
from pathlib import Path
import secrets
import shutil
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
EXE = Path("/Applications/Obsidian 2.app/Contents/MacOS/Obsidian")


def put(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value))


def run():
    if not EXE.exists():
        raise RuntimeError("Expected /Applications/Obsidian 2.app")
    with tempfile.TemporaryDirectory(prefix="profile-lab.",dir="/private/tmp") as tmp:
        lab=Path(tmp).resolve()
        vault=lab/("Study-"+secrets.token_hex(4))
        dot=vault/".obsidian"
        plugin=dot/"plugins/profile-workspace"
        shutil.copytree(ROOT/"integrations/obsidian",plugin)
        # Use the installed application version with the launcher's test-only plugin settings.
        env=dict(os.environ,HOME=tmp,CFFIXED_USER_HOME=tmp,TMPDIR=tmp)
        version=plistlib.loads((EXE.parents[1]/"Info.plist").read_bytes())["CFBundleShortVersionString"]
        setup="""
          import Launcher from "obsidian-launcher";
          const [vault,appPath,version] = process.argv.slice(1);
          const launcher = new Launcher();
          launcher.resolveVersion = async () => [version,version];
          console.log(await launcher.setupConfigDir({vault,appPath,appVersion:version,installerVersion:version}));
        """
        cmd=["node","--input-type=module","-e",setup,str(vault),str(EXE.parents[1]/"Resources/obsidian.asar"),version]
        config=subprocess.check_output(cmd,text=True,cwd=os.getenv("PROFILE_OBSIDIAN_TOOLS",ROOT),env=env)
        data=Path(config.strip()).resolve()
        if data.parent!=lab:
            raise RuntimeError("Expected a dedicated, temporary Obsidian directory")
        prefs=json.loads((data/"obsidian.json").read_text())
        prefs["cli"]=False
        put(data/"obsidian.json",prefs)
        put(data/"Preferences",{})
        put(dot/"community-plugins.json",["profile-workspace"])
        put(dot/"app.json",{"safeMode":False,"promptDelete":True})
        put(dot/"core-plugins.json",["file-explorer","workspaces"])
        for name in ("A","B","C","Personal"):
            (vault/(name+".md")).write_text("# "+name+"\n")
        def leaf(name):
            return {"id":name,"type":"leaf","state":{"type":"markdown","state":{"file":name+".md","mode":"source","source":False}}}
        def tabs(*names):
            return {"type":"tabs","id":secrets.token_hex(8),"children":[leaf(n) for n in names],"currentTab":len(names)-1}
        def layout(*sections):
            return {"main":{"type":"split","id":secrets.token_hex(8),"direction":"vertical","children":sections}}
        personal=layout(tabs("Personal"))
        personal["active"]="Personal"
        put(dot/"workspace.json",personal)
        study=layout(tabs("A","B"),tabs("C"))
        for section, percent in zip(study["main"]["children"], (60, 40)):
            section["dimension"]=percent
        study["active"]="B"
        put(dot/"workspaces.json",{"workspaces":{"Course":study}})
        main=plugin/"main.js"
        test=(ROOT/"Tools/obsidian_lab.js").read_text()
        main.write_text(main.read_text()+"\n"+test.replace("VAULT_HERE",json.dumps(str(vault))))
        def exercise(stage):
            with (lab/"run.log").open("w") as log:
                args=[str(EXE),"--user-data-dir="+str(data),"--use-mock-keychain","--disable-background-networking"]
                proc=subprocess.Popen(args,cwd=lab,env=env,stdout=log,stderr=log)
                try:
                    output=vault/"observed.json"
                    for _ in range(125):
                        if output.exists():
                            report=json.loads(output.read_text())
                            print(report)
                            if not report.get("passed"):
                                raise RuntimeError("Incomplete Obsidian restore")
                            if report["stage"] != stage:
                                raise RuntimeError("Wrong stage")
                            output.unlink()
                            break
                        if proc.poll() is not None:
                            raise RuntimeError("Isolated Obsidian instance did not start")
                        time.sleep(.2)
                    else:
                        print("Isolated startup", (data/"Session Storage").exists(), "Plugin started", (vault/"started.json").exists())
                        raise RuntimeError("No disposable vault report")
                finally:
                    if proc.poll() is None:
                        proc.terminate()
                        try:
                            proc.wait(timeout=6)
                        except subprocess.TimeoutExpired:
                            proc.kill()
                            proc.wait()
        exercise("saved")
        # Restart the disposable app without the linked window. The second run
        # must load the changed arrangement from the plugin's persisted data.
        put(dot/"workspace.json", personal)
        exercise("resume")
    print("Temporary vault and app data removed")


if __name__=="__main__":
    run()
