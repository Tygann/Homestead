"""Read the exact run-bound private lease using the existing bucket-scoped reader."""
from datetime import datetime, timezone
import hashlib
import hmac
import re
from urllib.request import Request, HTTPRedirectHandler

HOST = "ed74365772abc1e5091b0435505b6ed2.r2.cloudflarestorage.com"
BUCKET = "marketing-fixtures"
def signed_lease_request(run_id,key,secret,now=None):
    if not re.fullmatch(r"[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}",run_id or ""):
        raise ValueError("Expected an exact Apple build ID")
    return _signed_read(f"/{BUCKET}/studio/leases/{run_id.lower()}.json",key,secret,now)

def _signed_read(path,key,secret,now=None):
    if not re.fullmatch("[A-Za-z0-9]{32}", key or "") or not re.fullmatch("[A-Za-z0-9]{64}", secret or ""):
        raise ValueError("Expected the scoped marketing R2 credentials")
    when = (now or datetime.now(timezone.utc)).astimezone(timezone.utc)
    date = when.strftime("%Y%m%d")
    moment = when.strftime("%Y%m%dT%H%M%SZ")
    scope = f"{date}/auto/s3/aws4_request"
    method = "GET"
    body_hash = hashlib.sha256(b"").hexdigest()
    canonical_headers = f"host:{HOST}\nx-amz-content-sha256:{body_hash}\nx-amz-date:{moment}\n"
    signed_headers = "host;x-amz-content-sha256;x-amz-date"
    canonical = "\n".join((method,path,"",canonical_headers,signed_headers,body_hash))
    to_sign = "\n".join(("AWS4-HMAC-SHA256",moment,scope,hashlib.sha256(canonical.encode()).hexdigest()))
    signing_key = ("AWS4"+secret).encode()
    for token in (date,"auto","s3","aws4_request"):
        signing_key = hmac.new(signing_key,token.encode(),hashlib.sha256).digest()
    signature = hmac.new(signing_key,to_sign.encode(),hashlib.sha256).hexdigest()
    authorization = f"AWS4-HMAC-SHA256 Credential={key}/{scope}, SignedHeaders={signed_headers}, Signature={signature}"
    return Request("https://"+HOST+path,method=method,headers={
        "Host":HOST,"X-Amz-Content-Sha256":body_hash,"X-Amz-Date":moment,"Authorization":authorization})

class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self,*args,**kwargs):
        raise ValueError("Redirects are not allowed for private fixture requests")
