"""oliva-probe client-ip <peer> <xff>: the client address this backend resolves. It trusts
X-Forwarded-For only from a private peer (the gateway, on the app network)."""
import ipaddress
import sys

if len(sys.argv) != 4 or sys.argv[1] != "client-ip":
    sys.exit("usage: oliva-probe client-ip <peer> <x-forwarded-for>")
peer, xff = sys.argv[2], sys.argv[3]
print(xff.split(",")[0].strip() if ipaddress.ip_address(peer).is_private else peer)
