#!/usr/bin/env python3
"""Reference SRP6 salt/verifier for TrinityCore 3.3.5 (test oracle for docker/tc-account.c).

Usage: srp6_ref.py <username> <password> <salt_hex>
Prints: <SALT_HEX> <VERIFIER_HEX>, both uppercase, bytes in auth.account order.
"""
import hashlib
import sys

N = 0x894B645E89E1535BBDAD5B8B290650530801B18EBFBF5E8FAB3C82872A3E9BB7
G = 7


def main(argv):
    if len(argv) != 4:
        print("usage: srp6_ref.py <username> <password> <salt_hex>", file=sys.stderr)
        return 2
    user = argv[1].upper()
    password = argv[2].upper()
    salt = bytes.fromhex(argv[3])
    h1 = hashlib.sha1(f"{user}:{password}".encode("ascii")).digest()
    x = int.from_bytes(hashlib.sha1(salt + h1).digest(), "little")
    verifier = pow(G, x, N)
    print(f"{salt.hex().upper()} {verifier.to_bytes(32, 'little').hex().upper()}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
