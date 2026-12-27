import ssl
from http.server import BaseHTTPRequestHandler, HTTPServer


class RedirectHandler(BaseHTTPRequestHandler):
    def do_GET(self):
        content_length = int(self.headers.get("Content-Length", "0"))
        self.rfile.read(content_length)
        self.send_response(302)
        self.send_header("Location", "https://localhost:18444/")
        self.send_header("Content-Length", "0")
        self.end_headers()

    do_POST = do_GET


def main():
    server = HTTPServer(("0.0.0.0", 8443), RedirectHandler)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    context.load_cert_chain(certfile="/tls/cert-a.pem")
    server.socket = context.wrap_socket(server.socket, server_side=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
