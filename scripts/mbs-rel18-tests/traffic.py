#!/usr/bin/env python3
"""Test traffic of an MBS session.

  traffic.py send <host> <port> <count> [--tag N] [--interval 0.01]
      Sends numbered IPv4/UDP datagrams of 100 to 1200 bytes to the N6mb ingress tunnel of the MB-UPF.
  traffic.py receive <interface> <seconds> [--tag N] [--count N]
      Captures them on the TUN of the UE until it has count of them or the time is over.

Both print one line of JSON.
"""
import argparse
import json
import random
import socket
import struct
import time

MAGIC = b"MBSTEST"
HEADER = struct.Struct("!7sII")
SOURCE, GROUP, PORT = bytes([10, 200, 0, 1]), bytes([232, 1, 1, 1]), 5000


def send(args):
    out = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sizes = random.Random(args.tag)
    for seq in range(args.count):
        out.sendto(_packet(args.tag, seq, sizes.randint(100, 1200)), (args.host, args.port))
        time.sleep(args.interval)
    print(json.dumps({"sent": args.count}))


def _packet(tag, seq, size):
    data = HEADER.pack(MAGIC, tag, seq).ljust(size - 28, b"\xa5")
    udp = struct.pack("!HHHH", PORT, PORT, 8 + len(data), 0) + data
    ip = struct.pack("!BBHHHBBH4s4s", 0x45, 0, 20 + len(udp), seq & 0xFFFF, 0, 64, 17, 0, SOURCE, GROUP)
    return ip[:10] + struct.pack("!H", _checksum(ip)) + ip[12:] + udp


def _checksum(header):
    total = sum(struct.unpack("!10H", header))
    total = (total >> 16) + (total & 0xFFFF)
    return ~(total + (total >> 16)) & 0xFFFF


def receive(args):
    end = time.monotonic() + args.seconds
    seen, duplicates, last, gap = {}, 0, None, 0.0
    sock = _open(args.interface, end)
    while sock and len(seen) != args.count and (left := end - time.monotonic()) > 0:
        sock.settimeout(left)
        try:
            packet = sock.recv(65535)
        except OSError:  # timeout, or the interface went down: the UE was released
            time.sleep(0.05)
            continue
        if len(packet) < 28 + HEADER.size or packet[0] != 0x45 or packet[9] != 17:
            continue
        magic, tag, seq = HEADER.unpack_from(packet, 28)
        if magic != MAGIC or tag != args.tag:
            continue
        now = time.monotonic()
        gap, last = max(gap, now - last) if last else gap, now
        duplicates += seq in seen
        seen[seq] = True
    print(json.dumps({"received": len(seen), "duplicates": duplicates, "first": min(seen, default=None),
                      "last": max(seen, default=None), "max_gap_s": round(gap, 3)}))


def _open(interface, end):
    sock = socket.socket(socket.AF_PACKET, socket.SOCK_RAW, socket.htons(3))
    while time.monotonic() < end:
        try:
            sock.bind((interface, 0))
            return sock
        except OSError:  # the UE has no TUN yet, or not any more
            time.sleep(0.2)
    return None


parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
commands = parser.add_subparsers(dest="command", required=True)
sender = commands.add_parser("send")
sender.add_argument("host")
sender.add_argument("port", type=int)
sender.add_argument("count", type=int)
sender.add_argument("--tag", type=int, default=1)
sender.add_argument("--interval", type=float, default=0.01)
receiver = commands.add_parser("receive")
receiver.add_argument("interface")
receiver.add_argument("seconds", type=float)
receiver.add_argument("--tag", type=int, default=1)
receiver.add_argument("--count", type=int)
arguments = parser.parse_args()
send(arguments) if arguments.command == "send" else receive(arguments)
