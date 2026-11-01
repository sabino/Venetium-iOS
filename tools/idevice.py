#!/usr/bin/env python3
# Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
"""A device over USB, for testing: install the .ipa, read the app's log,
the crash reports and the system log. Python's standard library only.

On Windows, through Apple Mobile Device Support (iTunes' usbmuxd, on
127.0.0.1:27015) and the pairing record of a device that trusts this
computer (C:\\ProgramData\\Apple\\Lockdown); on Linux and macOS, through
usbmuxd's socket and /var/lib/lockdown. The services are lockdownd's, which
any iOS has: installation_proxy (the .ipa; a jailbroken device's AppSync
takes an ad hoc signature), house_arrest (an app's own directory),
crashreportcopymobile and syslog_relay.

    python tools/idevice.py info
    python tools/idevice.py install app/packages/ru.computershik.venetium_0.1.ipa
    python tools/idevice.py uninstall BUNDLE_ID
    python tools/idevice.py ls BUNDLE_ID [PATH]
    python tools/idevice.py get BUNDLE_ID PATH OUT
    python tools/idevice.py crashes [--pull DIR] [--name Venetium]
    python tools/idevice.py syslog [SECONDS] [--grep TEXT]
    python tools/idevice.py forward 2222 22      (a jailbroken device's SSH)
"""

import argparse
import os
import plistlib
import socket
import ssl
import struct
import sys
import tempfile
import time

LOCKDOWN_PORT = 62078


# --- usbmux ----------------------------------------------------------------------

def usbmux_socket():
    if sys.platform == "win32":
        return socket.create_connection(("127.0.0.1", 27015))
    sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    sock.connect("/var/run/usbmuxd")
    return sock


def usbmux_request(sock, message, tag=1):
    payload = plistlib.dumps(dict(message, ClientVersionString="venetium",
                                  ProgName="venetium"))
    sock.sendall(struct.pack("<IIII", 16 + len(payload), 1, 8, tag) + payload)
    length, = struct.unpack("<I", recv_exact(sock, 4))
    return plistlib.loads(recv_exact(sock, length - 4)[12:])


def recv_exact(sock, size):
    data = b""
    while len(data) < size:
        chunk = sock.recv(size - len(data))
        if not chunk:
            raise ConnectionError("connection closed")
        data += chunk
    return data


def devices():
    with usbmux_socket() as sock:
        reply = usbmux_request(sock, {"MessageType": "ListDevices"})
    return [(d["DeviceID"], d["Properties"]["SerialNumber"])
            for d in reply.get("DeviceList", [])
            if d["Properties"].get("ConnectionType", "USB") == "USB"]


def connect(device_id, port):
    """A socket to the device's |port|."""
    sock = usbmux_socket()
    reply = usbmux_request(sock, {"MessageType": "Connect",
                                  "DeviceID": device_id,
                                  "PortNumber": socket.htons(port)})
    if reply.get("Number") != 0:
        sock.close()
        raise ConnectionError("usbmux: no connection to port %d (%s)"
                              % (port, reply))
    return sock


# --- lockdown ---------------------------------------------------------------------

def pair_record(udid):
    root = (os.path.join(os.environ.get("ALLUSERSPROFILE", "C:\\ProgramData"),
                         "Apple", "Lockdown") if sys.platform == "win32"
            else "/var/lib/lockdown")
    with open(os.path.join(root, udid + ".plist"), "rb") as f:
        return plistlib.load(f)


def tls_wrap(sock, pair):
    """The device's TLS (TLS 1.0 and SHA-1 certificates on old iOS), with
    this computer's certificate from the pairing record."""
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    ctx.minimum_version = ssl.TLSVersion.MINIMUM_SUPPORTED
    ctx.set_ciphers("ALL:@SECLEVEL=0")
    # (Old lockdownd has no secure renegotiation extension.)
    ctx.options |= getattr(ssl, "OP_LEGACY_SERVER_CONNECT", 0x4)
    fd, path = tempfile.mkstemp(suffix=".pem")
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(pair["HostCertificate"] + b"\n" + pair["HostPrivateKey"])
        ctx.load_cert_chain(path)
    finally:
        os.unlink(path)
    return ctx.wrap_socket(sock)


def plist_send(sock, message):
    data = plistlib.dumps(message)
    sock.sendall(struct.pack(">I", len(data)) + data)


def plist_recv(sock):
    length, = struct.unpack(">I", recv_exact(sock, 4))
    return plistlib.loads(recv_exact(sock, length))


class Device:
    def __init__(self, udid=None):
        found = devices()
        if not found:
            raise SystemExit("no device on USB")
        match = [d for d in found if udid in (None, d[1])]
        if not match:
            raise SystemExit("no device %s (have: %s)" % (udid, found))
        self.device_id, self.udid = match[0]
        self.pair = pair_record(self.udid)
        self.lockdown = connect(self.device_id, LOCKDOWN_PORT)
        self.request({"Request": "QueryType"})
        reply = self.request({"Request": "StartSession",
                              "HostID": self.pair["HostID"],
                              "SystemBUID": self.pair["SystemBUID"]})
        if "Error" in reply:
            raise SystemExit("lockdown: %s (unlock the device and trust this "
                             "computer)" % reply["Error"])
        if reply.get("EnableSessionSSL"):
            self.lockdown = tls_wrap(self.lockdown, self.pair)

    def request(self, message):
        plist_send(self.lockdown, dict(message, Label="venetium"))
        return plist_recv(self.lockdown)

    def value(self, key=None, domain=None):
        message = {"Request": "GetValue"}
        if key:
            message["Key"] = key
        if domain:
            message["Domain"] = domain
        return self.request(message).get("Value")

    def service(self, name):
        reply = self.request({"Request": "StartService", "Service": name})
        if "Port" not in reply:
            raise SystemExit("lockdown: no service %s (%s)" % (name, reply))
        sock = connect(self.device_id, reply["Port"])
        if reply.get("EnableServiceSSL"):
            sock = tls_wrap(sock, self.pair)
        return sock


# --- AFC (files) -----------------------------------------------------------------

AFC_MAGIC = b"CFA6LPAA"
AFC_STATUS, AFC_DATA, AFC_READ_DIR = 1, 2, 3
AFC_REMOVE_PATH, AFC_MAKE_DIR, AFC_GET_FILE_INFO = 8, 9, 10
AFC_FILE_OPEN, AFC_FILE_OPEN_RES, AFC_FILE_READ = 13, 14, 15
AFC_FILE_WRITE, AFC_FILE_CLOSE = 16, 20
AFC_RDONLY, AFC_WRONLY = 1, 3


class AFC:
    def __init__(self, sock):
        self.sock = sock
        self.packet = 0

    def call(self, op, header=b"", payload=b""):
        this = 40 + len(header)
        self.sock.sendall(AFC_MAGIC + struct.pack(
            "<QQQQ", this + len(payload), this, self.packet, op) + header +
            payload)
        self.packet += 1
        head = recv_exact(self.sock, 40)
        if head[:8] != AFC_MAGIC:
            raise ConnectionError("AFC: bad reply")
        entire, this, _, op = struct.unpack("<QQQQ", head[8:])
        data = recv_exact(self.sock, entire - 40)
        if op == AFC_STATUS:
            code, = struct.unpack("<Q", data[:8])
            if code:
                raise OSError("AFC error %d" % code)
            return b""
        return data

    def listdir(self, path):
        names = self.call(AFC_READ_DIR, path.encode() + b"\0").split(b"\0")
        return sorted(n.decode() for n in names if n and n not in (b".", b".."))

    def info(self, path):
        parts = self.call(AFC_GET_FILE_INFO, path.encode() + b"\0").split(b"\0")
        return {parts[i].decode(): parts[i + 1].decode()
                for i in range(0, len(parts) - 1, 2)}

    def mkdir(self, path):
        self.call(AFC_MAKE_DIR, path.encode() + b"\0")

    def remove(self, path):
        try:
            self.call(AFC_REMOVE_PATH, path.encode() + b"\0")
        except OSError:
            pass

    def read(self, path):
        reply = self.call(AFC_FILE_OPEN,
                          struct.pack("<Q", AFC_RDONLY) + path.encode() + b"\0")
        handle = reply[:8]
        data = b""
        while True:
            chunk = self.call(AFC_FILE_READ, handle + struct.pack("<Q", 1 << 20))
            if not chunk:
                break
            data += chunk
        self.call(AFC_FILE_CLOSE, handle)
        return data

    def write(self, path, data, progress=None):
        reply = self.call(AFC_FILE_OPEN,
                          struct.pack("<Q", AFC_WRONLY) + path.encode() + b"\0")
        handle = reply[:8]
        for at in range(0, len(data), 1 << 20):
            self.call(AFC_FILE_WRITE, handle, data[at:at + (1 << 20)])
            if progress:
                progress(min(at + (1 << 20), len(data)), len(data))
        self.call(AFC_FILE_CLOSE, handle)


def house_arrest(device, bundle_id):
    """AFC on |bundle_id|'s own directory (Documents/, Library/, tmp/)."""
    sock = device.service("com.apple.mobile.house_arrest")
    plist_send(sock, {"Command": "VendContainer", "Identifier": bundle_id})
    reply = plist_recv(sock)
    if reply.get("Status") != "Complete":
        raise SystemExit("house_arrest: %s" % reply)
    return AFC(sock)


# --- commands ---------------------------------------------------------------------

def cmd_info(device, args):
    for key in ("DeviceName", "ProductType", "ProductVersion", "BuildVersion",
                "CPUArchitecture", "UniqueDeviceID"):
        print("%-16s %s" % (key, device.value(key)))


def cmd_install(device, args):
    data = open(args.ipa, "rb").read()
    afc = AFC(device.service("com.apple.afc"))
    try:
        afc.mkdir("PublicStaging")
    except OSError:
        pass
    staged = "PublicStaging/" + os.path.basename(args.ipa)
    afc.remove(staged)

    def progress(done, total):
        print("\rupload %3d%%" % (done * 100 // total), end="", flush=True)

    afc.write(staged, data, progress)
    print()
    proxy = device.service("com.apple.mobile.installation_proxy")
    plist_send(proxy, {"Command": "Install", "PackagePath": staged,
                       "ClientOptions": {}})
    while True:
        reply = plist_recv(proxy)
        if "Error" in reply:
            raise SystemExit("install: %s %s" % (
                reply["Error"], reply.get("ErrorDescription", "")))
        status = reply.get("Status")
        print("install: %s %s" % (status, reply.get("PercentComplete", "")))
        if status == "Complete":
            break
    afc.remove(staged)


def cmd_uninstall(device, args):
    proxy = device.service("com.apple.mobile.installation_proxy")
    plist_send(proxy, {"Command": "Uninstall",
                       "ApplicationIdentifier": args.bundle,
                       "ClientOptions": {}})
    while True:
        reply = plist_recv(proxy)
        if "Error" in reply:
            raise SystemExit("uninstall: %s %s" % (
                reply["Error"], reply.get("ErrorDescription", "")))
        status = reply.get("Status")
        print("uninstall: %s %s" % (status, reply.get("PercentComplete", "")))
        if status == "Complete":
            break


def cmd_ls(device, args):
    afc = house_arrest(device, args.bundle)
    for name in afc.listdir(args.path):
        info = afc.info(args.path.rstrip("/") + "/" + name)
        print("%10s  %s" % (info.get("st_size", ""), name))


def cmd_get(device, args):
    afc = house_arrest(device, args.bundle)
    data = afc.read(args.path)
    with open(args.out, "wb") as f:
        f.write(data)
    print("%s: %d bytes" % (args.out, len(data)))


def cmd_crashes(device, args):
    # The mover puts new reports where the copy service sees them.
    try:
        mover = device.service("com.apple.crashreportmover")
        mover.settimeout(10)
        recv_exact(mover, 4)  # "ping"
    except (OSError, SystemExit):
        pass
    afc = AFC(device.service("com.apple.crashreportcopymobile"))
    names = [n for n in afc.listdir("/") if args.name in n]
    for name in names:
        print(name)
        if args.pull:
            os.makedirs(args.pull, exist_ok=True)
            with open(os.path.join(args.pull, name), "wb") as f:
                f.write(afc.read("/" + name))


def cmd_syslog(device, args):
    sock = device.service("com.apple.syslog_relay")
    sock.settimeout(1)
    end = time.time() + args.seconds
    buffer = b""
    while time.time() < end:
        try:
            chunk = sock.recv(65536)
        except socket.timeout:
            continue
        if not chunk:
            break
        buffer += chunk.replace(b"\0", b"")
        *lines, buffer = buffer.split(b"\n")
        for line in lines:
            text = line.decode("utf-8", "replace")
            if not args.grep or args.grep in text:
                # (As UTF-8 whatever the console's code page: a device's log
                # has any character.)
                sys.stdout.buffer.write(text.encode("utf-8") + b"\n")
                sys.stdout.buffer.flush()


def cmd_forward(device, args):
    """A local port to one of the device's (iproxy's job): its SSH, say."""
    import threading

    def pipe(a, b):
        try:
            while True:
                data = a.recv(65536)
                if not data:
                    break
                b.sendall(data)
        except OSError:
            pass
        finally:
            for s in (a, b):
                try:
                    s.shutdown(socket.SHUT_RDWR)
                except OSError:
                    pass

    server = socket.create_server(("127.0.0.1", args.local))
    print("127.0.0.1:%d -> device:%d" % (args.local, args.remote), flush=True)
    while True:
        client, _ = server.accept()
        remote = connect(device.device_id, args.remote)
        for a, b in ((client, remote), (remote, client)):
            threading.Thread(target=pipe, args=(a, b), daemon=True).start()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--udid")
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("info")
    p = sub.add_parser("install")
    p.add_argument("ipa")
    p = sub.add_parser("uninstall")
    p.add_argument("bundle")
    p = sub.add_parser("ls")
    p.add_argument("bundle")
    p.add_argument("path", nargs="?", default="/")
    p = sub.add_parser("get")
    p.add_argument("bundle")
    p.add_argument("path")
    p.add_argument("out")
    p = sub.add_parser("crashes")
    p.add_argument("--pull")
    p.add_argument("--name", default="")
    p = sub.add_parser("syslog")
    p.add_argument("seconds", nargs="?", type=float, default=30)
    p.add_argument("--grep")
    p = sub.add_parser("forward")
    p.add_argument("local", type=int)
    p.add_argument("remote", type=int)
    args = parser.parse_args()
    device = Device(args.udid)
    globals()["cmd_" + args.command](device, args)


if __name__ == "__main__":
    main()
