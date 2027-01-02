"""Loopback-only synthetic 1Panel v2 fixture for the iOS Simulator; no real credentials or writes."""
import hashlib
import base64
import struct
import json
import re
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit, parse_qs
class Panel(BaseHTTPRequestHandler):
    protocol_version="HTTP/1.1"
    # Website state is local, synthetic, and shared by fixture requests.
    domain_lock=threading.Lock()
    domains={21:{"id":21,"domain":"fixture.invalid","port":80,"ssl":False}}
    next_domain_id=22
    def website_domain_fixture(self,path,body):
        def bad(message): return self.send_body(422,{"code":422,"message":message,"data":None})
        with self.domain_lock:
            if path=="/api/v2/websites/domains/11" and self.command=="GET":
                return self.send_body(200,{"code":200,"message":"success","data":list(self.domains.values())})
            if path=="/api/v2/websites/domains" and self.command=="POST":
                if not isinstance(body,dict) or type(body.get("websiteID")) is not int or body["websiteID"]!=11 or body.get("domainStr")!="":
                    return bad("Incorrect website ID or domainStr")
                entries=body.get("domains")
                if not isinstance(entries,list) or len(entries)!=1 or not isinstance(entries[0],dict):
                    return bad("One domain object required")
                entry=entries[0];name=entry.get("domain")
                if (not isinstance(name,str) or not re.fullmatch(r"ui-[a-f0-9]{8}[.]fixture[.]invalid",name) or
                    entry.get("host")!=name or type(entry.get("port")) is not int or entry["port"]!=80 or
                    entry.get("ssl") is not False or set(entry.keys())!={"domain","host","port","ssl"}):
                    return bad("Incorrect native domain record")
                if any(d["domain"]==name for d in self.domains.values()):
                    return bad("Duplicate domain")
                i=self.__class__.next_domain_id;self.__class__.next_domain_id+=1
                self.domains[i]={"id":i,"domain":name,"port":80,"ssl":False}
                return self.send_body(200,{"code":200,"message":"success","data":None})
            if path=="/api/v2/websites/domains/del" and self.command=="POST":
                if not isinstance(body,dict) or set(body.keys())!={"id"} or type(body.get("id")) is not int or body["id"]<=21 or body["id"] not in self.domains:
                    return bad("Wrong temporary domain ID")
                del self.domains[body["id"]]
                return self.send_body(200,{"code":200,"message":"success","data":None})
        return self.send_body(405,{"code":405,"message":"Unexpected method or path","data":None})
    def api(self):
        path=urlsplit(self.path).path
        if path=="/health": return self.send_body(200,{"fixture":"ok"})
        ts=self.headers.get("1Panel-Timestamp","")
        valid=ts.isdigit() and abs(int(ts)-time.time())<=120 and self.headers.get("1Panel-Token")==hashlib.md5(f"1panelpublic-ui-fixture{ts}".encode()).hexdigest()
        if not valid:
            self.close_connection=True
            return self.send_body(401,{"code":401,"message":"Invalid fixture signature","data":None})
        if path=="/api/v2/hosts/terminal/local":
            q=parse_qs(urlsplit(self.path).query)
            if (q.get("source")!=["host"] or q.get("operateNode")!=["local"] or
                int(q.get("cols",["0"])[0])<2 or int(q.get("rows",["0"])[0])<2):
                return self.send_body(400,{"code":400,"message":"Wrong terminal target"})
            return self.terminal_fixture()
        body=None
        if self.command=="POST":
            n=int(self.headers.get("Content-Length",0));raw=self.rfile.read(n)
            try: body=json.loads(raw) if raw else None
            except ValueError: return self.send_body(400,{"code":400,"message":"Invalid JSON","data":None})
        if path in {"/api/v2/websites/domains/11","/api/v2/websites/domains","/api/v2/websites/domains/del"}:
            return self.website_domain_fixture(path,body)
        current={"cpuUsedPercent":12.5,"memoryUsedPercent":25,"memoryTotal":8192,"memoryUsed":2048,"uptime":86400,"timeSinceUptime":"1 day"}
        values={
          "/api/v2/dashboard/base/all/all":{"hostname":"Mono CI Host","os":"Linux","prettyDistro":"Fixture Linux","cpuCores":4,"virtualizationSystem":json.dumps({"hostname":"INTERNAL_HOST_ONLY","virtualizationSystem":"","virtualizationRole":"","hostId":"DO_NOT_DISPLAY"}),"currentInfo":current},
          "/api/v2/dashboard/current/all/all":current,
          "/api/v2/dashboard/base/os":{"prettyDistro":"Fixture Linux"},
          "/api/v2/hosts/disks":{"totalDisks":1,"totalCapacity":1048576,"disks":[{"device":"fixture-disk","size":"1 MiB","mountPoint":"/"}]},
          "/api/v2/files/search":{"path":"/","items":[{"name":"fixture.txt","path":"/fixture.txt","isDir":False,"size":13,"mode":"0644"}],"itemTotal":1},
          "/api/v2/files/read":{"path":"/fixture.txt","name":"fixture.txt","content":"Fixture file."},
          "/api/v2/files/content":{"path":"/fixture.txt","name":"fixture.txt","content":"Fixture file."},
          "/api/v2/apps/installed/check":{"isExist":True,"status":"Running","appInstallId":9},
          "/api/v2/websites/11":{"id":11,"primaryDomain":"fixture.invalid","alias":"fixture","status":"Running","type":"static","protocol":"HTTP","remark":"Fixture website detail from API","siteDir":"/public","webSiteGroupId":1},
          "/api/v2/websites/search":{"total":1,"items":[{"id":11,"primaryDomain":"fixture.invalid","alias":"fixture","status":"Running"}]},
          "/api/v2/containers/search":{"total":1,"items":[{"containerID":"fixture","containerName":"Fixture Container","name":"Fixture Container","state":"running"}]},
        }
        if path not in values: return self.send_body(404,{"code":404,"message":"No fixture for this route","data":None})
        return self.send_body(200,{"code":200,"message":"success","data":values[path]})
    def terminal_fixture(self):
        """Tiny local RFC6455 smoke fixture. Only emits fixed display text and answers Ping/Close; never executes input."""
        if self.headers.get("Upgrade","").lower()!="websocket" or self.headers.get("Sec-WebSocket-Version")!="13":
            return self.send_body(426,{"code":426,"message":"WebSocket required"})
        key=self.headers.get("Sec-WebSocket-Key","")
        try:
            if len(base64.b64decode(key,validate=True))!=16: raise ValueError()
        except (ValueError,TypeError): return self.send_body(400,{"code":400,"message":"Bad handshake"})
        accept=base64.b64encode(hashlib.sha1((key+"258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode("ascii")).digest()).decode("ascii")
        self.send_response(101);self.send_header("Upgrade","websocket");self.send_header("Connection","Upgrade")
        self.send_header("Sec-WebSocket-Accept",accept);self.end_headers()
        def send(op,payload):
            n=len(payload);hdr=bytes([0x80|op,n]) if n<=125 else bytes([0x80|op,126])+struct.pack("!H",n)
            self.wfile.write(hdr+payload);self.wfile.flush()
        # OSC 2 sets the real native emulator title. UI tests wait for that effect, not a canned status label.
        banner=b"\x1b]2;Mono PTY Fixture\x07Native terminal connected.\r\n"
        self.close_connection=True;self.connection.settimeout(35)
        try:
            send(1,json.dumps({"type":"cmd","data":base64.b64encode(banner).decode("ascii")}).encode("utf-8"))
            while True:
                header=self.rfile.read(2)
                if len(header)!=2: return
                op=header[0]&15;masked=bool(header[1]&0x80);n=header[1]&127
                if not masked or n==127: return
                if n==126:
                    length=self.rfile.read(2)
                    if len(length)<2:return
                    n=struct.unpack("!H",length)[0]
                if n>4096:return
                mask=self.rfile.read(4);payload=self.rfile.read(n)
                if len(mask)!=4 or len(payload)!=n:return
                raw=bytes(b^mask[i%4] for i,b in enumerate(payload))
                if op==8:send(8,raw[:125]);return
                if op==9:send(10,raw[:125])
                # Terminal input and resize frames are deliberately ignored; no host shell.
        except (ConnectionError,TimeoutError,OSError):return
    do_GET=do_POST=api
    def send_body(self,code,data):
        d=json.dumps(data).encode();self.send_response(code);self.send_header("Content-Type","application/json");self.send_header("Content-Length",str(len(d)));self.end_headers();self.wfile.write(d)
if __name__=="__main__":ThreadingHTTPServer(("127.0.0.1",18437),Panel).serve_forever()
