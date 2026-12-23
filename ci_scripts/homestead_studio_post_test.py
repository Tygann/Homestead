"""Optional Apple-native exporter; only the exact leased successful test may upload."""
import base64
from datetime import datetime, timezone, timedelta
import hashlib
import io
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
from urllib.error import HTTPError
from urllib.parse import parse_qs, urlsplit
from urllib.request import Request, build_opener
import zipfile

from marketing_r2 import HOST, BUCKET, NoRedirect, signed_lease_request
import marketing_capture as capture

UUID=re.compile(r"[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}")
HEX=re.compile(r"[a-f0-9]{64}")
MAX_ARCHIVE=256*1024*1024
MAX_LEASE=16384
WORKFLOWS={"iphone":"Marketing Matrix iPhone (Private)","duo-outer":"Marketing Matrix Duo Folded (Private)",
           "duo-inner":"Marketing Matrix Duo Unfolded (Private)","ipad":"Marketing Matrix iPad (Private)"}
HEADERS={"Content-Type":"application/zip","If-None-Match":"*"}

def require(ok,message):
    if not ok:raise ValueError(message)

ROLES={"iphone":"iphone-18-pro","ipad":"ipad-13-m5","duo-outer":"duo-outer","duo-inner":"duo-inner"}
def expected_paths(role):
    appearances=("dark","light") if role=="iphone" else ("dark",)
    return [f"{a}/{s}.png" for a in appearances for s in capture.PROFILES[ROLES[role]][-1]]

def profile(env):
    p=next((role for role, name in ROLES.items() if name==env.get("HOMESTEAD_MARKETING_PROFILE")),None)
    if (env.get("HOMESTEAD_STUDIO_POST_TEST")!="1" or env.get("HOMESTEAD_MARKETING_CAPTURE")!="1" or
        env.get("CI")!="TRUE" or env.get("CI_XCODE_CLOUD")!="TRUE" or
        env.get("CI_START_CONDITION")!="manual" or env.get("CI_BRANCH")!="arc/homestead-marketing-capture" or
        env.get("CI_XCODE_SCHEME")!="Homestead" or env.get("CI_XCODEBUILD_ACTION")!="test-without-building" or
        env.get("CI_XCODEBUILD_EXIT_CODE")!="0" or p not in WORKFLOWS or env.get("CI_WORKFLOW")!=WORKFLOWS[p]):
        return None
    model=capture.PROFILES[ROLES[p]][0]
    allowed={model} if p!="ipad" else {model,model+" (12GB)",model+" (16GB)"}
    require(env.get("CI_TEST_DESTINATION_DEVICE_TYPE") in allowed and env.get("CI_TEST_DESTINATION_RUNTIME")=="iOS 27.3"
            and UUID.fullmatch(env.get("CI_TEST_DESTINATION_UDID","")),"Invalid Apple matrix destination")
    require(("HOMESTEAD_MARKETING_APPEARANCE" not in env if p=="iphone" else
             env.get("HOMESTEAD_MARKETING_APPEARANCE")=="dark"),"Invalid Apple matrix appearance")
    return p

def get_lease(run_id):
    key=os.environ.pop("MARKETING_R2_ACCESS_KEY_ID","")
    secret=os.environ.pop("MARKETING_R2_SECRET_ACCESS_KEY","")
    try:
        req=signed_lease_request(run_id,key,secret)
        with build_opener(NoRedirect()).open(req,timeout=30) as response:
            raw=response.read(MAX_LEASE+1)
        require(0<len(raw)<=MAX_LEASE,"Invalid lease size")
        return json.loads(raw)
    except HTTPError as e:
        if e.code==404:return None
        raise ValueError("Private Apple lease read failed") from None
    except Exception:
        raise ValueError("Private Apple lease read failed") from None

def validate_lease(v,env,p,now=None):
    now=now or datetime.now(timezone.utc)
    require(isinstance(v,dict) and set(v)=={"schemaVersion","identity","objectPath","uploadUrl","headers","expiresAt"}
            and type(v["schemaVersion"]) is int and v["schemaVersion"]==1,"Invalid lease envelope")
    i=v["identity"]
    fields={"schemaVersion","app","requestId","runId","actionId","workflowId","productId","sourceCommit","role","appearance","buildNumber"}
    require(isinstance(i,dict) and set(i)==fields|{"macOSBuild"} and
            type(i["schemaVersion"]) is int and i["schemaVersion"]==1 and i["app"]=="homestead","Invalid lease identity")
    for k in ("requestId","runId","actionId","workflowId","productId"):
        require(isinstance(i[k],str) and UUID.fullmatch(i[k]),"Invalid lease UUID")
    for k,e in (("runId","CI_BUILD_ID"),("workflowId","CI_WORKFLOW_ID"),("productId","CI_PRODUCT_ID")):
        require(i[k].lower()==env.get(e,"").lower(),"Lease does not match Apple build identity")
    require(isinstance(i["sourceCommit"],str) and re.fullmatch(r"[a-f0-9]{40}",i["sourceCommit"]) and i["sourceCommit"]==env.get("CI_COMMIT")
            and type(i["buildNumber"]) is int and i["buildNumber"]>0 and str(i["buildNumber"])==env.get("CI_BUILD_NUMBER")
            and i["role"]==p and i["appearance"]==("both" if p=="iphone" else "dark"),"Lease does not match Apple source or profile")
    require(isinstance(i["macOSBuild"],str) and re.fullmatch(r"[0-9]{2}[A-Z][0-9]{2,4}",i["macOSBuild"]),"Invalid required host build")
    path=f"/{BUCKET}/studio/captures/{i['requestId'].lower()}/apple-native/{i['runId'].lower()}.zip"
    require(v["objectPath"]==path and v["headers"]==HEADERS,"Invalid lease object scope")
    u=urlsplit(v["uploadUrl"])
    q=parse_qs(u.query,strict_parsing=True,keep_blank_values=True)
    required={"X-Amz-Algorithm","X-Amz-Content-Sha256","X-Amz-Credential","X-Amz-Date","X-Amz-Expires","X-Amz-SignedHeaders","X-Amz-Signature"}
    require(u.scheme=="https" and u.netloc==HOST and u.path==path and not u.fragment and set(q)==required
            and all(len(a)==1 for a in q.values()),"Invalid scoped upload destination")
    q={k:x[0] for k,x in q.items()}
    stamp=datetime.strptime(q["X-Amz-Date"],"%Y%m%dT%H%M%SZ").replace(tzinfo=timezone.utc)
    require(q["X-Amz-Algorithm"]=="AWS4-HMAC-SHA256" and q["X-Amz-Content-Sha256"]=="UNSIGNED-PAYLOAD"
            and re.fullmatch(r"[A-Za-z0-9]{32}/"+stamp.strftime("%Y%m%d")+r"/auto/s3/aws4_request",q["X-Amz-Credential"])
            and q["X-Amz-SignedHeaders"]=="content-type;host;if-none-match" and HEX.fullmatch(q["X-Amz-Signature"])
            and re.fullmatch(r"[1-9][0-9]{0,3}",q["X-Amz-Expires"]),"Unexpected scoped SigV4 upload")
    lifetime=int(q["X-Amz-Expires"])
    expire=datetime.fromisoformat(v["expiresAt"].replace("Z","+00:00"))
    require(0<lifetime<=7200 and -60<=(now-stamp).total_seconds() and expire>now
            and abs((expire-(stamp+timedelta(seconds=lifetime))).total_seconds())<1 and now<stamp+timedelta(seconds=lifetime),
            "Expired or invalid upload lease")
    return i

def archive_native(output,p,i,now=None):
    paths=["capture.json",*expected_paths(p)]
    seen={x.relative_to(output).as_posix() for x in output.rglob("*") if not x.is_dir() or x.is_symlink()}
    require(seen==set(paths),"Unexpected native export inventory")
    manifest=json.loads((output/"capture.json").read_text())
    require(set(manifest)=={"schemaVersion","app","mode","source","capturedAt","build","dimensions","scenes","files"} and
            manifest["schemaVersion"]==1 and manifest["app"]=="Homestead" and manifest["mode"]=="fictional-marketing",
            "Invalid fictional capture provenance")
    model,_,size,display,orientation,posture,scenes=capture.PROFILES[ROLES[p]]
    source=manifest["source"]
    require(source=={"kind":"xcode-cloud-native","verifiedTest":"MarketingCaptureTests/testCaptureFictionalListing","appleBuildId":i["runId"]},
            "Invalid native result provenance")
    build=manifest["build"]
    require(set(build)=={"baseSHA","device","reportedDevice","orientation","posture","osVersion","osBuild","profile","display"} and
            build["baseSHA"]==i["sourceCommit"] and build["device"]==model and build["reportedDevice"] in
            ({model,"iPhone"} if p.startswith("duo-") else {model}) and build["orientation"]==orientation and
            build["posture"]==posture and build["osVersion"]=="27.3" and build["osBuild"]=="24C64" and
            build["profile"]==ROLES[p] and build["display"]==display and manifest["dimensions"]==list(size) and manifest["scenes"]==list(scenes),
            "Invalid native capture metadata")
    stamp=datetime.fromisoformat(manifest["capturedAt"].replace("Z","+00:00"))
    now=now or datetime.now(timezone.utc)
    require(stamp.tzinfo is not None and now-timedelta(minutes=10)<=stamp<=now+timedelta(minutes=1),"Invalid capture timestamp")
    require(set(manifest["files"])==set(paths[1:]),"Native export manifest mismatch")
    stream=io.BytesIO()
    total=0
    with zipfile.ZipFile(stream,"w",compression=zipfile.ZIP_DEFLATED) as z:
        for path in paths:
            f=output/path
            require(f.is_file() and not f.is_symlink(),"Invalid native export file")
            size=f.stat().st_size
            total+=size
            require(0<size<=(1024*1024 if path=="capture.json" else 40*1024*1024) and total<=MAX_ARCHIVE,
                    "Native export exceeds archive limit")
            data=f.read_bytes()
            if path!="capture.json":
                require(manifest["files"][path]=={"bytes":len(data),"sha256":hashlib.sha256(data).hexdigest()},
                        "Native capture changed after verification")
            info=zipfile.ZipInfo(path,date_time=(1980,1,1,0,0,0))
            info.create_system=3
            info.external_attr=0o100600 << 16
            info.compress_type=zipfile.ZIP_DEFLATED
            z.writestr(info,data)
    result=stream.getvalue()
    require(0<len(result)<=MAX_ARCHIVE,"Native archive exceeds upload limit")
    return result

def put_archive(v,data):
    try:
        with build_opener(NoRedirect()).open(Request(v["uploadUrl"],method="PUT",headers=HEADERS,data=data),timeout=120) as response:
            response.read(1024)
    except Exception:
        # urllib exceptions can include the signed bearer URL. Never propagate them.
        raise ValueError("Private native archive upload failed") from None

def receipt(i,data):
    r={**i,"archiveBytes":len(data),"archiveSha256":hashlib.sha256(data).hexdigest()}
    canonical=json.dumps(r,sort_keys=True,separators=(",",":"),ensure_ascii=False).encode()
    return "STUDIO_NATIVE_RECEIPT_V1 "+base64.urlsafe_b64encode(canonical).decode().rstrip("=")

def verify_host_build(i):
    # Native proof only: check actual Apple host before the export, not just the
    # simulator runtime or the requested lease value. The authenticated receipt
    # carries that same run-bound field only after success.
    build=subprocess.check_output(["/usr/bin/sw_vers","-buildVersion"],text=True,timeout=10).strip()
    require(isinstance(i["macOSBuild"],str) and re.fullmatch(r"[0-9]{2}[A-Z][0-9]{2,4}",i["macOSBuild"]) and build==i["macOSBuild"],"Apple proof host build mismatch")

def run(env):
    p=profile(env)
    if p is None:return
    run_id=env.get("CI_BUILD_ID","")
    require(UUID.fullmatch(run_id),"Invalid Apple build ID")
    v=get_lease(run_id)
    if v is None:return
    i=validate_lease(v,env,p)
    verify_host_build(i)
    path=Path(env.get("CI_RESULT_BUNDLE_PATH",""))
    require(path.is_absolute() and path.is_dir() and path.suffix==".xcresult" and not path.is_symlink(),"Missing native Apple result bundle")
    with tempfile.TemporaryDirectory(prefix="homestead-studio-native-") as scratch:
        output=Path(scratch)/"native"
        capture.export(ROLES[p],path,output,i["sourceCommit"],i["appearance"],"xcode-cloud-native",i["runId"],
                       expected_udid=env["CI_TEST_DESTINATION_UDID"])
        data=archive_native(output,p,i)
        # Revalidate expiration after export. No secret URL passed as subprocess argument.
        validate_lease(v,env,p)
        put_archive(v,data)
        print(receipt(i,data),flush=True)

if __name__=="__main__":
    try:run(os.environ)
    except Exception:
        # No raw errors, URLs, environment values, or Apple result data in logs.
        raise SystemExit("Private studio post-test export failed") from None
