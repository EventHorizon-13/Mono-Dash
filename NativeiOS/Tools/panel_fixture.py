"""Loopback-only synthetic 1Panel v2 fixture for the iOS Simulator; no real credentials or writes."""
import hashlib
import json
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit
class Panel(BaseHTTPRequestHandler):
    def api(self):
        path=urlsplit(self.path).path
        if path=="/health": return self.send_body(200,{"fixture":"ok"})
        ts=self.headers.get("1Panel-Timestamp","")
        valid=ts.isdigit() and abs(int(ts)-time.time())<=120 and self.headers.get("1Panel-Token")==hashlib.md5(f"1panelpublic-ui-fixture{ts}".encode()).hexdigest()
        if not valid: return self.send_body(401,{"code":401,"message":"Invalid fixture signature","data":None})
        if self.command=="POST":
            n=int(self.headers.get("Content-Length",0));self.rfile.read(n)
        current={"cpuUsedPercent":12.5,"memoryUsedPercent":25,"memoryTotal":8192,"memoryUsed":2048,"uptime":86400,"timeSinceUptime":"1 day"}
        values={
          "/api/v2/dashboard/base/all/all":{"hostname":"Mono CI Host","os":"Linux","prettyDistro":"Fixture Linux","cpuCores":4,"currentInfo":current},
          "/api/v2/dashboard/current/all/all":current,
          "/api/v2/dashboard/base/os":{"prettyDistro":"Fixture Linux"},
          "/api/v2/files/search":{"path":"/","items":[{"name":"fixture.txt","path":"/fixture.txt","isDir":False,"size":13,"mode":"0644"}],"itemTotal":1},
          "/api/v2/files/read":{"path":"/fixture.txt","name":"fixture.txt","content":"Fixture file."},
          "/api/v2/files/content":{"path":"/fixture.txt","name":"fixture.txt","content":"Fixture file."},
          "/api/v2/websites/search":{"total":1,"items":[{"id":11,"primaryDomain":"fixture.invalid","alias":"fixture","status":"Running"}]},
          "/api/v2/containers/search":{"total":1,"items":[{"containerID":"fixture","containerName":"Fixture Container","name":"Fixture Container","state":"running"}]},
        }
        if path not in values: return self.send_body(404,{"code":404,"message":"No fixture for this route","data":None})
        return self.send_body(200,{"code":200,"message":"success","data":values[path]})
    do_GET=do_POST=api
    def send_body(self,code,data):
        d=json.dumps(data).encode();self.send_response(code);self.send_header("Content-Type","application/json");self.send_header("Content-Length",str(len(d)));self.end_headers();self.wfile.write(d)
if __name__=="__main__":ThreadingHTTPServer(("127.0.0.1",18437),Panel).serve_forever()
