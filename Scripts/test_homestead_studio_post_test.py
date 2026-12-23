import hashlib, io, json, os, sys, tempfile, unittest, zipfile
from datetime import datetime, timezone, timedelta
from pathlib import Path
from unittest.mock import patch
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"ci_scripts"))
import homestead_studio_post_test as post

U="11111111-1111-1111-1111-111111111111"
V="22222222-2222-2222-2222-222222222222"
W="33333333-3333-3333-3333-333333333333"
X="44444444-4444-4444-4444-444444444444"
Y="55555555-5555-5555-5555-555555555555"
SHA="a"*40
NOW=datetime(2026,12,22,18,tzinfo=timezone.utc)
def env():
 return {"HOMESTEAD_STUDIO_POST_TEST":"1","HOMESTEAD_MARKETING_CAPTURE":"1","HOMESTEAD_MARKETING_PROFILE":"ipad-13-m5","HOMESTEAD_MARKETING_APPEARANCE":"dark","CI":"TRUE","CI_XCODE_CLOUD":"TRUE","CI_START_CONDITION":"manual","CI_BRANCH":"arc/homestead-marketing-capture","CI_XCODE_SCHEME":"Homestead","CI_XCODEBUILD_ACTION":"test-without-building","CI_XCODEBUILD_EXIT_CODE":"0","CI_WORKFLOW":"Marketing Matrix iPad (Private)","CI_TEST_DESTINATION_DEVICE_TYPE":"iPad Pro 13-inch (M5)","CI_TEST_DESTINATION_RUNTIME":"iOS 27.3","CI_TEST_DESTINATION_UDID":Y,"CI_BUILD_ID":U,"CI_WORKFLOW_ID":V,"CI_PRODUCT_ID":W,"CI_COMMIT":SHA,"CI_BUILD_NUMBER":"123"}
def lease():
 path=f"/{post.BUCKET}/studio/captures/{X}/apple-native/{U}.zip"
 query="X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Content-Sha256=UNSIGNED-PAYLOAD&X-Amz-Credential="+"a"*32+"/20261222/auto/s3/aws4_request&X-Amz-Date=20261222T180000Z&X-Amz-Expires=3600&X-Amz-SignedHeaders=content-type;host;if-none-match&X-Amz-Signature="+"a"*64
 return {"schemaVersion":1,"identity":{"schemaVersion":1,"app":"homestead","requestId":X,"runId":U,"actionId":Y,"workflowId":V,"productId":W,"sourceCommit":SHA,"role":"ipad","appearance":"dark","buildNumber":123,"macOSBuild":"26C62"},"objectPath":path,"uploadUrl":"https://"+post.HOST+path+"?"+query,"headers":dict(post.HEADERS),"expiresAt":"2026-12-22T19:00:00Z"}
class Native(unittest.TestCase):
 def test_guard(self):
  self.assertEqual(post.profile(env()),"ipad")
  for key,value in [("HOMESTEAD_STUDIO_POST_TEST","0"),("HOMESTEAD_MARKETING_CAPTURE","0"),("CI_BRANCH","main"),("CI_XCODEBUILD_ACTION","archive"),("CI_START_CONDITION","git"),("CI_XCODEBUILD_EXIT_CODE","1"),("HOMESTEAD_MARKETING_PROFILE","unknown")]:
   e=env();e[key]=value
   with patch.object(post,"get_lease") as get,patch.object(post,"put_archive") as put:
    post.run(e);get.assert_not_called();put.assert_not_called()
  e=env();e.pop("HOMESTEAD_STUDIO_POST_TEST")
  self.assertIsNone(post.profile(e))
  e=env();e["CI_TEST_DESTINATION_RUNTIME"]="iOS 27.2"
  with self.assertRaises(ValueError): post.profile(e)
 def test_roles(self):
  for role,p,device,w,appearance in [("iphone","iphone-18-pro","iPhone 18 Pro","iPhone",None),("duo-outer","duo-outer","iPhone Duo","Duo Folded","dark"),("duo-inner","duo-inner","iPhone Duo","Duo Unfolded","dark")]:
   e=env();e.update(HOMESTEAD_MARKETING_PROFILE=p,CI_TEST_DESTINATION_DEVICE_TYPE=device,CI_WORKFLOW="Marketing Matrix "+w+" (Private)")
   if appearance is None:e.pop("HOMESTEAD_MARKETING_APPEARANCE")
   self.assertEqual(post.profile(e),role)
 def test_lease_and_host(self):
  i=post.validate_lease(lease(),env(),"ipad",NOW)
  with patch.object(post.subprocess,"check_output",return_value="26C62\n"):post.verify_host_build(i)
  with patch.object(post.subprocess,"check_output",return_value="26C63\n"):
   with self.assertRaises(ValueError):post.verify_host_build(i)
  for key,value in [("runId",Y),("workflowId",Y),("productId",Y),("sourceCommit","b"*40),("macOSBuild","bad"),("appearance","both"),("role","iphone"),("fixtureSha256","a"*64)]:
   v=lease();v["identity"][key]=value
   with self.assertRaises(ValueError):post.validate_lease(v,env(),"ipad",NOW)
  v=lease();v["identity"].pop("macOSBuild")
  with self.assertRaises(ValueError):post.validate_lease(v,env(),"ipad",NOW)
  v=lease();v["uploadUrl"]=v["uploadUrl"].replace(post.HOST,"evil.invalid")
  with self.assertRaises(ValueError):post.validate_lease(v,env(),"ipad",NOW)
  v=lease();v["headers"].pop("If-None-Match")
  with self.assertRaises(ValueError):post.validate_lease(v,env(),"ipad",NOW)
  with self.assertRaises(ValueError):post.validate_lease(lease(),env(),"ipad",NOW+timedelta(hours=2))
 def test_missing_lease_no_upload(self):
  with patch.object(post,"get_lease",return_value=None),patch.object(post,"put_archive") as put:post.run(env());put.assert_not_called()
 def test_invalid_lease_closes(self):
  with patch.object(post,"get_lease",return_value={"bad":True}),patch.object(post,"put_archive") as put:
   with self.assertRaises(ValueError):post.run(env())
   put.assert_not_called()
 def test_deterministic_archive(self):
  with tempfile.TemporaryDirectory() as d:
   o=Path(d);files={}
   for p in post.expected_paths("ipad"):
    f=o/p;f.parent.mkdir(exist_ok=True);f.write_bytes(b"capture");files[p]={"bytes":7,"sha256":hashlib.sha256(b"capture").hexdigest()}
   m={"schemaVersion":1,"app":"Homestead","mode":"fictional-marketing","source":{"kind":"xcode-cloud-native","appleBuildId":U,"verifiedTest":"MarketingCaptureTests/testCaptureFictionalListing"},"capturedAt":NOW.isoformat(),"build":{"baseSHA":SHA,"device":"iPad Pro 13-inch (M5)","reportedDevice":"iPad Pro 13-inch (M5)","orientation":"landscape","posture":None,"osVersion":"27.3","osBuild":"24C64","profile":"ipad-13-m5","display":1},"dimensions":[2752,2064],"scenes":list(post.capture.SCENES),"files":files}
   (o/"capture.json").write_text(json.dumps(m))
   a=post.archive_native(o,"ipad",lease()["identity"],NOW);self.assertEqual(a,post.archive_native(o,"ipad",lease()["identity"],NOW))
   self.assertEqual(set(zipfile.ZipFile(io.BytesIO(a)).namelist()),{"capture.json",*files})
   (o/post.expected_paths("ipad")[0]).write_bytes(b"changed")
   with self.assertRaises(ValueError):post.archive_native(o,"ipad",lease()["identity"],NOW)
 def test_upload_guard_and_redaction(self):
  v=lease()
  with patch.object(post,"build_opener") as factory:
   factory.return_value.open.side_effect=RuntimeError("secret signed URL")
   with self.assertRaisesRegex(ValueError,"^Private native archive upload failed$"):post.put_archive(v,b"test")
   req=factory.return_value.open.call_args.args[0]
   self.assertEqual(req.get_method(),"PUT")
   self.assertEqual(req.get_header("If-none-match"),"*")
   self.assertEqual(factory.return_value.open.call_count,1)
 def test_archive_timestamp_and_symlink(self):
  with tempfile.TemporaryDirectory() as d:
   o=Path(d);files={}
   for p in post.expected_paths("ipad"):
    f=o/p;f.parent.mkdir(exist_ok=True);f.write_bytes(b"capture");files[p]={"bytes":7,"sha256":hashlib.sha256(b"capture").hexdigest()}
   m={"schemaVersion":1,"app":"Homestead","mode":"fictional-marketing","source":{"kind":"xcode-cloud-native","appleBuildId":U,"verifiedTest":"MarketingCaptureTests/testCaptureFictionalListing"},"capturedAt":(NOW-timedelta(hours=1)).isoformat(),"build":{"baseSHA":SHA,"device":"iPad Pro 13-inch (M5)","reportedDevice":"iPad Pro 13-inch (M5)","orientation":"landscape","posture":None,"osVersion":"27.3","osBuild":"24C64","profile":"ipad-13-m5","display":1},"dimensions":[2752,2064],"scenes":list(post.capture.SCENES),"files":files}
   (o/"capture.json").write_text(json.dumps(m))
   with self.assertRaises(ValueError):post.archive_native(o,"ipad",lease()["identity"],NOW)
   m["capturedAt"]=NOW.isoformat();(o/"capture.json").write_text(json.dumps(m))
   f=o/post.expected_paths("ipad")[0];f.unlink();f.symlink_to(o/post.expected_paths("ipad")[1])
   with self.assertRaises(ValueError):post.archive_native(o,"ipad",lease()["identity"],NOW)
 def test_attachment_scope(self):
  import struct
  from unittest.mock import patch
  c=post.capture
  with tempfile.TemporaryDirectory() as d:
   root=Path(d);result=root/"result.xcresult";result.mkdir();output=root/"out"
   device={"deviceId":Y,"modelName":"iPad Pro 13-inch (M5)","osVersion":"27.3","osBuildNumber":"24C64","architecture":"arm64","platform":"iOS Simulator"}
   summary={"passedTests":1,"failedTests":0,"skippedTests":0,"result":"Passed","devicesAndConfigurations":[{"device":device}]}
   items=[{"suggestedHumanReadableName":f"homestead-marketing-dark-{scene}_1.png","exportedFileName":f"{scene}.png","deviceId":Y,"isAssociatedWithFailure":False} for scene in c.SCENES]
   def fake(*args):
    if args[1]=="get":return json.dumps(summary).encode()
    dst=Path(args[-1]);dst.mkdir()
    for a in items:(dst/a["exportedFileName"]).write_bytes(b"\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR"+struct.pack(">II",2752,2064))
    (dst/"manifest.json").write_text(json.dumps([{"testIdentifier":"MarketingCaptureTests/testCaptureFictionalListing()","attachments":items}]))
    return b""
   with patch.object(c,"run",side_effect=fake):
    c.export("ipad-13-m5",result,output,SHA,"dark","xcode-cloud-native",U,expected_udid=Y)
    with self.assertRaises(ValueError):c.export("ipad-13-m5",result,output,SHA,"dark","xcode-cloud-native",U,expected_udid=Y)
    items[0]["isAssociatedWithFailure"]=True
    with self.assertRaises(ValueError):c.export("ipad-13-m5",result,root/"bad",SHA,"dark","xcode-cloud-native",U,expected_udid=Y)
    items[0]["isAssociatedWithFailure"]=False;device["deviceId"]=X
    with self.assertRaises(ValueError):c.export("ipad-13-m5",result,root/"wrong",SHA,"dark","xcode-cloud-native",U,expected_udid=Y)
if __name__=="__main__":unittest.main()
