import json,base64
used=set()
import http.server as web,ssl,threading,os,signal
os.chdir("build/checks/tls")
class Handler(web.BaseHTTPRequestHandler):
 def log_message(self,*a):pass
 def do_PUT(self):
  length=int(self.headers.get('Content-Length',0))
  data=self.rfile.read(length)
  valid=length==1048576 and data==b'x'*length and self.path.startswith('/batch/')
  self.send_response(201 if valid else 400)
  self.end_headers()
 def do_POST(self):
  payload=self.rfile.read(int(self.headers.get("Content-Length",0)))
  if self.path=="/v1/sendmyhealth/pair":
   b=json.loads(payload)
   t=self.headers.get("Authorization","")
   if not t.startswith("Bearer ") or len(t)!=50 or self.headers.get("X-Id") or set(b.keys())!={"schema","url"} or t in used:
    self.send_response(403)
    self.end_headers()
    return
   used.add(t)
   if b["url"].endswith("/redirect"):
    self.send_response(307)
    self.send_header("Location","https://localhost:41362/receive")
    self.end_headers()
    return
   if b["url"].endswith("/switch"): b["url"]="https://example.org/"
   if b["url"].endswith("/inject"): b["groups"]=["nutrition"]
   b["headers"]={"X-Id":"sample-user"}
   b["bearer"]="test-only"
   b["pkcs12"]=base64.b64encode(open('client.p12','rb').read()).decode()
   self.send_response(200)
   self.send_header('Content-Type','application/json')
   self.end_headers()
   self.wfile.write(json.dumps(b).encode())
   return
  if self.path=='/mtls':
   ok=self.connection.getpeercert() and self.headers.get('X-Id')=="sample-user" and self.headers.get('Authorization')=='Bearer test-only'
   self.send_response(204 if ok else 403)
   self.end_headers()
   return
  if self.path=="/redirect":
   self.send_response(307)
   self.send_header("Location","https://localhost:41362/receive")
  elif self.path == '/receive':
   self.send_response(204)
  else:self.send_response(404)
  self.end_headers()
for port,cert in [(41361,'localhost'),(41362,'localhost'),(41363,'bad'),(41364,'localhost')]:
 server=web.HTTPServer(('127.0.0.1',port),Handler)
 ctx=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
 ctx.load_cert_chain(cert+'.crt',cert+'.key')
 if port in [41361,41364]:
  ctx.load_verify_locations('ca.pem')
  ctx.verify_mode=ssl.CERT_REQUIRED if port==41361 else ssl.CERT_OPTIONAL
 server.socket=ctx.wrap_socket(server.socket,server_side=True)
 threading.Thread(target=server.serve_forever,daemon=True).start()
open('pid','w').write(str(os.getpid()))
signal.alarm(1200)
signal.pause()
