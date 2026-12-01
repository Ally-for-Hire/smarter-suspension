"""Sets the Garry's Mod Workshop tags on an existing item (SteamCMD uploads cannot set tags).

    python tools/workshop_tags.py [ITEM_ID]

Needs the Steam client running and signed in as the item's owner. Uses the 64-bit Steam API that ships with Garry's
Mod (bin/win64/steam_api64.dll) as appid 4000, and changes only the tags: "Addon", the addon.json type and its tags
(capitalised the way the in-game publisher does), e.g. Addon, tool, Build, Realism. gmpublish cannot do it: it only
edits items that are already tagged as addons. The item ID defaults to .github/workshop_id.
"""
import ctypes
import json
import os
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GMOD = os.environ.get("GMOD_DIR", r"C:\Program Files (x86)\Steam\steamapps\common\GarrysMod")
APPID = 4000
SUBMIT_RESULT = 3404  # SubmitItemUpdateResult_t callback id


class ParamStrings(ctypes.Structure):  # SteamParamStringArray_t
    _fields_ = [("strings", ctypes.POINTER(ctypes.c_char_p)), ("count", ctypes.c_int32)]


class SubmitResult(ctypes.Structure):  # SubmitItemUpdateResult_t (8-byte packing)
    _fields_ = [("result", ctypes.c_int32), ("needs_legal", ctypes.c_bool), ("id", ctypes.c_uint64)]


def wanted_tags():
    with open(os.path.join(ROOT, "addon.json"), encoding="utf-8") as f:
        meta = json.load(f)
    return ["Addon", meta["type"].lower()] + [t.capitalize() for t in meta.get("tags", [])]


def main():
    if len(sys.argv) > 1:
        item = int(sys.argv[1])
    else:
        with open(os.path.join(ROOT, ".github", "workshop_id"), encoding="utf-8") as f:
            item = int("".join(ch for ch in f.read() if ch.isdigit()))
    tags = wanted_tags()
    print("Item %d: setting tags %s" % (item, tags))

    # SteamAPI reads steam_appid.txt from the working folder: use a fresh one
    work = tempfile.mkdtemp(prefix="ss_tags_")
    with open(os.path.join(work, "steam_appid.txt"), "w") as f:
        f.write(str(APPID))
    os.chdir(work)
    api = ctypes.CDLL(os.path.join(GMOD, "bin", "win64", "steam_api64.dll"))

    err = ctypes.create_string_buffer(1024)
    api.SteamAPI_InitFlat.restype = ctypes.c_int
    if api.SteamAPI_InitFlat(err) != 0:
        sys.exit("Steam API did not start (is the Steam client running and signed in?): " + err.value.decode(errors="replace"))
    try:
        api.SteamAPI_SteamUGC_v021.restype = ctypes.c_void_p
        api.SteamAPI_SteamUtils_v010.restype = ctypes.c_void_p
        ugc, utils = api.SteamAPI_SteamUGC_v021(), api.SteamAPI_SteamUtils_v010()
        api.SteamAPI_ISteamUGC_StartItemUpdate.restype = ctypes.c_uint64
        api.SteamAPI_ISteamUGC_StartItemUpdate.argtypes = [ctypes.c_void_p, ctypes.c_uint32, ctypes.c_uint64]
        handle = api.SteamAPI_ISteamUGC_StartItemUpdate(ugc, APPID, item)

        arr = (ctypes.c_char_p * len(tags))(*[t.encode() for t in tags])
        strings = ParamStrings(ctypes.cast(arr, ctypes.POINTER(ctypes.c_char_p)), len(tags))
        api.SteamAPI_ISteamUGC_SetItemTags.restype = ctypes.c_bool
        # the last argument (bAllowAdminTags) exists in newer SDKs; older ones ignore it
        api.SteamAPI_ISteamUGC_SetItemTags.argtypes = [ctypes.c_void_p, ctypes.c_uint64, ctypes.POINTER(ParamStrings), ctypes.c_bool]
        if not api.SteamAPI_ISteamUGC_SetItemTags(ugc, handle, ctypes.byref(strings), False):
            sys.exit("SetItemTags was refused.")

        api.SteamAPI_ISteamUGC_SubmitItemUpdate.restype = ctypes.c_uint64
        api.SteamAPI_ISteamUGC_SubmitItemUpdate.argtypes = [ctypes.c_void_p, ctypes.c_uint64, ctypes.c_char_p]
        call = api.SteamAPI_ISteamUGC_SubmitItemUpdate(ugc, handle, None)
        if call == 0:
            sys.exit("SubmitItemUpdate did not start.")

        api.SteamAPI_ISteamUtils_IsAPICallCompleted.restype = ctypes.c_bool
        api.SteamAPI_ISteamUtils_IsAPICallCompleted.argtypes = [ctypes.c_void_p, ctypes.c_uint64, ctypes.POINTER(ctypes.c_bool)]
        api.SteamAPI_ISteamUtils_GetAPICallResult.restype = ctypes.c_bool
        api.SteamAPI_ISteamUtils_GetAPICallResult.argtypes = [ctypes.c_void_p, ctypes.c_uint64, ctypes.c_void_p,
                                                              ctypes.c_int, ctypes.c_int, ctypes.POINTER(ctypes.c_bool)]
        failed = ctypes.c_bool(False)
        deadline = time.time() + 120
        while not api.SteamAPI_ISteamUtils_IsAPICallCompleted(utils, call, ctypes.byref(failed)):
            if time.time() > deadline:
                sys.exit("No answer from Steam within 2 minutes.")
            api.SteamAPI_RunCallbacks()
            time.sleep(0.1)
        res = SubmitResult()
        ok = api.SteamAPI_ISteamUtils_GetAPICallResult(utils, call, ctypes.byref(res), ctypes.sizeof(res),
                                                      SUBMIT_RESULT, ctypes.byref(failed))
        if not ok or failed.value:
            sys.exit("Steam did not return a result for the update.")
        if res.result != 1:  # k_EResultOK
            sys.exit("Steam refused the update: EResult %d (2 = generic failure, 8 = invalid parameter, "
                     "15 = access denied: not the item's owner)." % res.result)
        print("Done: tags set on https://steamcommunity.com/sharedfiles/filedetails/?id=%d" % item)
        if res.needs_legal:
            print("Steam says this account still has to accept the Workshop legal agreement:")
            print("  https://steamcommunity.com/sharedfiles/workshoplegalagreement")
    finally:
        api.SteamAPI_Shutdown()


if __name__ == "__main__":
    main()
