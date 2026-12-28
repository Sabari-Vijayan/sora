import 'dart:io';

/// Accepts RFC1918 IPv4 addresses and loopback (for tests only).
bool isLocalRoomAddress(InternetAddress address) {
  if (address.type != InternetAddressType.IPv4) return false;
  if (address.isLoopback) return true;
  final bytes = address.rawAddress;
  return bytes[0] == 10 ||
      (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
      (bytes[0] == 192 && bytes[1] == 168);
}
