"""Store each preset's keys in the signed-in user's OS credential store."""
import ctypes as c
import sys

SERVICE = b"DebateArena.API.v3"


def mac(action, name, data):
    lib = c.CDLL("/System/Library/Frameworks/Security.framework/Security")
    ident = name.encode()
    args = (None, len(SERVICE), SERVICE, len(ident), ident)
    item, buf, size = c.c_void_p(), c.c_void_p(), c.c_uint32()
    status = lib.SecKeychainFindGenericPassword(
        *args, c.byref(size), c.byref(buf), c.byref(item))
    if status == -25300:
        if action == "delete":
            return
        if action == "write" and not lib.SecKeychainAddGenericPassword(*args, len(data), data, None):
            return
        raise OSError("Keychain unavailable")
    if status:
        raise OSError("Cannot access Keychain")
    try:
        if action == "read":
            return c.string_at(buf, size.value)
        if action == "delete":
            status = lib.SecKeychainItemDelete(item)
        else:
            status = lib.SecKeychainItemModifyAttributesAndData(item, None, len(data), data)
        if status:
            raise OSError("Keychain update failed")
    finally:
        lib.SecKeychainItemFreeContent(None, buf)
        c.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation").CFRelease(item)


def windows(action, name, data):
    from ctypes.wintypes import DWORD, FILETIME, LPWSTR, BOOL
    class Credential(c.Structure):
        _fields_ = [
            ("flags", DWORD), ("type", DWORD), ("target", LPWSTR), ("comment", LPWSTR),
            ("modified", FILETIME), ("size", DWORD), ("blob", c.c_void_p),
            ("persist", DWORD), ("count", DWORD), ("attributes", c.c_void_p),
            ("alias", LPWSTR), ("user", LPWSTR)]
    api = c.WinDLL("Advapi32", use_last_error=True)
    ptr = c.POINTER(Credential)
    api.CredReadW.argtypes = [LPWSTR, DWORD, DWORD, c.POINTER(ptr)]
    api.CredWriteW.argtypes = [ptr, DWORD]
    api.CredDeleteW.argtypes = [LPWSTR, DWORD, DWORD]
    api.CredFree.argtypes = [c.c_void_p]
    api.CredFree.restype = None
    target = SERVICE.decode() + "/" + name
    if action == "read":
        p = ptr()
        if api.CredReadW(target, 1, 0, c.byref(p)):
            try:
                return c.string_at(p.contents.blob, p.contents.size)
            finally:
                api.CredFree(p)
    elif action == "write":
        buf = c.create_string_buffer(data)
        entry = Credential(type=1, target=target, size=len(data),
                           blob=c.addressof(buf), persist=2, user="DebateArena")
        if api.CredWriteW(c.byref(entry), 0):
            return
    elif api.CredDeleteW(target, 1, 0) or c.get_last_error() == 1168:
        return
    raise OSError("Credential Manager unavailable")


def credential(action, name, data=b""):
    if sys.platform == "darwin":
        return mac(action, name, data)
    if sys.platform == "win32":
        return windows(action, name, data)
    raise OSError("Unsupported OS")
