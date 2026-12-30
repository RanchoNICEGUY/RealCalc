#!/usr/bin/env python3
"""只读核对 RealCalc 签名后、归档前的应用目录。只接受外部独立审过的基线。"""

import argparse
from collections import Counter
from contextlib import ExitStack, contextmanager
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import stat
import sys
from xml.parsers.expat import ExpatError
from struct import error as StructError

APP = "RealCalc.app"
PLIST = "Contents/Info.plist"
EXE = "Contents/MacOS/RealCalc"
SEAL = "Contents/_CodeSignature/CodeResources"
RES = "Contents/Resources/"
ICON = RES + "AppIcon.icns"
ICON_SET = RES + "Assets.xcassets/AppIcon.appiconset/"
SKINS = RES + "skins/"
SOUNDS = RES + "sounds/"
FIXED = {PLIST: "info", EXE: "exec", SEAL: "seal", ICON: "icon",
         ICON_SET + "Contents.json": "icons-json"}
RULES = {(ICON_SET, ".png"): "icons-png", (SKINS, ".png"): "skin-png",
         (SKINS, ".json"): "skin-json", (SOUNDS, ".wav"): "sound"}
EXPECTED = Counter({kind: 1 for kind in FIXED.values()})
EXPECTED.update({"icons-png": 10, "skin-png": 7, "skin-json": 4, "sound": 2})
COUNT = sum(EXPECTED.values())
MAX_FILE = 64 * 1024 * 1024
MAX_TOTAL = 128 * 1024 * 1024
MAX_MANIFEST = 64 * 1024
ALLOWED_LEAF = re.compile(r"[A-Za-z0-9][A-Za-z0-9_@+ .-]{0,119}")
BLOCK = re.compile(
    r"rom|firmware|boot|flash|snapshot|secret|token|pass(?:word|wd)|private|"
    r"cookie|credential|session|auth|keychain|id_rsa|api[-_ ]?key|"
    r"(?:^|[. _-])(?:img|bin|sav|dump|nand|tns|tno|tco|tcc|8xu|8cu|8eu|"
    r"env|key|pem|pfx|p12|p8|crt|db|sqlite3?|log|mobileprovision|"
    r"gz|xz|7z|tar|zip|rar|pkg|dmg|iso)(?:[. _-]|$)", re.I)
# 当前工程中的按键反馈文件以 key_ 开头，仅允许完整文件名。
KEY_SOUNDS = {SOUNDS + "key_up.wav", SOUNDS + "key_down.wav"}


class Rejected(Exception):
    """未通过发布策略。消息不含路径、内容或指纹。"""


def require(condition, reason):
    if not condition:
        raise Rejected(reason)


def reject_duplicates(pairs):
    result = {}
    for key, value in pairs:
        require(key not in result, "JSON 含重复字段")
        result[key] = value
    return result


def invalid_number(_):
    raise Rejected("JSON 含无效数值")


def decode_json(data):
    try:
        return json.loads(data.decode("utf-8"), object_pairs_hook=reject_duplicates,
                          parse_constant=invalid_number)
    except (ValueError, UnicodeError, RecursionError):
        raise Rejected("无法读取约定格式的 JSON") from None


def category(path):
    require(isinstance(path, str) and len(path) <= 220, "清单路径不符合约定")
    if path in FIXED:
        return FIXED[path]
    prefix, slash, leaf = path.rpartition("/")
    require(slash and ALLOWED_LEAF.fullmatch(leaf) and ".." not in leaf,
            "清单含异常文件名")
    require(path in KEY_SOUNDS or not BLOCK.search(leaf), "清单包含受限文件标记")
    kind = RULES.get((prefix + "/", Path(leaf).suffix))
    require(kind is not None, "清单超出公开包的目录或类型约定")
    return kind


def parse_manifest(data):
    review = decode_json(data)
    require(isinstance(review, dict) and set(review) == {"schema", "version", "files"}
            and type(review["schema"]) is int and review["schema"] == 1,
            "基线须采用版本 1 的清单格式")
    require(isinstance(review["version"], str)
            and re.fullmatch(r"[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}", review["version"]),
            "基线版本号格式不正确")
    files = review["files"]
    require(isinstance(files, dict) and len(files) == COUNT, "基线文件数量与发行结构不符")
    require(len({p.casefold() for p in files}) == COUNT, "基线路径存在大小写冲突")
    require(Counter(category(p) for p in files) == EXPECTED, "基线缺少必要文件类别")
    require(all(isinstance(h, str) and re.fullmatch("[0-9a-f]{64}", h)
                for h in files.values()), "基线摘要格式不正确")
    return review


def identity(st):
    return (st.st_dev, st.st_ino, st.st_mode, st.st_nlink,
            st.st_size, st.st_mtime_ns, st.st_ctime_ns)


def lstat(parent, name):
    return os.stat(name, dir_fd=parent, follow_symlinks=False)


@contextmanager
def child(parent, name, directory, before=None):
    """先核对类型，再用目录描述符打开；任何链接或替换迹象均停止。"""
    st = lstat(parent, name)
    require(not stat.S_ISLNK(st.st_mode), "存在符号链接")
    require(stat.S_ISDIR(st.st_mode) if directory else stat.S_ISREG(st.st_mode),
            "目录项类型异常")
    if not directory:
        require(st.st_nlink == 1, "文件存在硬链接")
    require(before is None or identity(st) == before, "检查期间目录项发生变化")
    flags = os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK
    if directory:
        flags |= os.O_DIRECTORY
    fd = os.open(name, flags, dir_fd=parent)
    try:
        require(identity(os.fstat(fd)) == identity(st), "打开时对象已变动")
        yield fd
    finally:
        os.close(fd)


@contextmanager
def open_dir(path):
    """从根或当前工作目录开始，不解析路径中的符号链接和上级引用。"""
    require(".." not in path.parts and path.anchor in ("", "/"), "路径含上级引用或非法根")
    with ExitStack() as stack:
        fd = os.open(path.anchor or ".", os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        stack.callback(os.close, fd)
        for part in path.parts[1 if path.anchor else 0:]:
            fd = stack.enter_context(child(fd, part, True))
        yield fd


def read_bytes(fd, limit):
    st = os.fstat(fd)
    require(0 < st.st_size <= limit, "文件为空或大小超限")
    data = bytearray()
    while len(data) <= st.st_size:
        piece = os.read(fd, min(256 * 1024, st.st_size + 1 - len(data)))
        if not piece:
            break
        data.extend(piece)
    require(len(data) == st.st_size and identity(os.fstat(fd)) == identity(st),
            "读取期间文件发生变化")
    return bytes(data)


def read_manifest(path):
    require(not any(p.casefold().endswith(".app") for p in path.absolute().parts[:-1]),
            "基线必须独立存放在应用目录外")
    require(path.suffix == ".json" and not BLOCK.search(path.name)
            and not path.name.startswith("."), "请选择独立维护的 JSON 基线")
    with open_dir(path.parent) as directory, child(directory, path.name, False) as fd:
        require(not os.fstat(fd).st_mode & 0o7133, "基线不能带有执行、特殊或额外写入权限")
        data = read_bytes(fd, MAX_MANIFEST)
        require(identity(os.fstat(fd)) == identity(lstat(directory, path.name)), "基线已变动")
    return parse_manifest(data)


def expected_tree(files):
    tree = {}
    for path in files:
        node = tree
        for part in path.split("/")[:-1]:
            node = node.setdefault(part, {})
        node[path.rsplit("/", 1)[-1]] = None
    return tree


def listing(fd):
    names = set()
    with os.scandir(fd) as items:
        for item in items:
            names.add(item.name)
            require(len(names) <= COUNT, "目录含未批准文件或子目录")
    return names


def check_payload(path, raw, version):
    """摘要匹配后再检查必要结构。此处不做完整的二进制解析或代码签名验证。"""
    if path in (PLIST, SEAL):
        require(len(raw) <= 2 * 1024 * 1024 and b"<!ENTITY" not in raw.upper(),
                "应用清单格式超出检查范围")
        try:
            obj = plistlib.loads(raw)
        except (ValueError, TypeError, OverflowError, RecursionError, IndexError, KeyError,
                ExpatError, StructError, plistlib.InvalidFileException):
            raise Rejected("应用清单格式无效") from None
        require(isinstance(obj, dict), "应用清单必须为字典")
        if path == PLIST:
            fields = {"CFBundleIdentifier": "com.rancho.RealCalc", "CFBundleExecutable": "RealCalc",
                      "CFBundlePackageType": "APPL", "CFBundleShortVersionString": version,
                      "LSMinimumSystemVersion": "15.0"}
            require(all(obj.get(k) == v for k, v in fields.items()), "应用身份、版本或平台不符")
        else:
            require(any(isinstance(obj.get(k), dict) and obj[k] for k in ("files", "files2")),
                    "签名资源表结构异常")
    elif path == EXE:
        require(len(raw) >= 32 and raw.startswith(b"\xcf\xfa\xed\xfe\x0c\x00\x00\x01")
                and raw[12:16] == b"\x02\x00\x00\x00", "主程序不符合 arm64 Mach-O 头部约定")
    elif path.endswith(".json"):
        require(len(raw) <= 2 * 1024 * 1024 and isinstance(decode_json(raw), (dict, list)),
                "资源 JSON 结构异常")
    elif path == ICON:
        require(raw.startswith(b"icns") and int.from_bytes(raw[4:8], "big") == len(raw),
                "图标头部不符合预期")
    elif path.endswith(".png"):
        require(raw.startswith(b"\x89PNG\r\n\x1a\n"), "图像头部不符合预期")
    elif path.endswith(".wav"):
        require(raw.startswith(b"RIFF") and raw[8:12] == b"WAVE", "声音资源头部不符合预期")


def verify(app, manifest):
    require(app.name == APP, "仅核验名为 RealCalc.app 的目录")
    review = read_manifest(manifest)
    approved = review["files"]
    tree = expected_tree(approved)
    seen = {}
    size = 0
    root_id = None

    def visit(directory, children, prefix, mode):
        nonlocal size
        require(listing(directory) == set(children), "发现未批准或缺失的文件或目录")
        for leaf, nested in children.items():
            path = prefix + leaf
            st = lstat(directory, leaf)
            require(st.st_dev == root_id[0], "包包含跨文件系统的目录项")
            require(not st.st_mode & 0o7022, "包中存在特殊权限或可由组或其他用户写入的文件")
            if mode == "shape":
                seen[path] = identity(st)
            else:
                require(identity(st) == seen[path], "检查期间目录项发生变化")
            if nested is not None:
                with child(directory, leaf, True, seen[path]) as sub:
                    visit(sub, nested, path + "/", mode)
                continue
            require(stat.S_ISREG(st.st_mode) and st.st_nlink == 1, "文件为链接或特殊对象")
            if path == EXE:
                require(bool(st.st_mode & stat.S_IXUSR), "主程序缺少所有者执行权限")
            else:
                require(not st.st_mode & 0o111, "非主程序文件不应带有执行权限")
            if mode == "shape":
                size += st.st_size
                require(0 < st.st_size <= MAX_FILE and size <= MAX_TOTAL, "文件大小超出约定")
            elif mode == "content":
                with child(directory, leaf, False, seen[path]) as fd:
                    raw = read_bytes(fd, MAX_FILE)
                    require(hashlib.sha256(raw).hexdigest() == approved[path], "文件内容与审定摘要不符")
                    check_payload(path, raw, review["version"])
                    del raw

    with open_dir(app) as root:
        root_id = identity(os.fstat(root))
        require(not root_id[2] & 0o7022, "应用目录权限不符合约定")
        for phase in ("shape", "content", "final"):
            visit(root, tree, "", phase)
            require(identity(os.fstat(root)) == root_id, "应用目录发生变化")
    with open_dir(app) as root:
        require(identity(os.fstat(root)) == root_id, "应用目录已替换")
    require(read_manifest(manifest) == review, "检查期间基线已改变")
    return COUNT


class Parser(argparse.ArgumentParser):
    def error(self, message):
        self.exit(2, "参数不完整或无效，请用 --help 查看用法。\n")


def main(argv=None):
    parser = Parser(description=__doc__)
    parser.add_argument("app", type=Path, help="已签名的 RealCalc.app 目录")
    parser.add_argument("--manifest", required=True, type=Path, help="包外经独立批准的 JSON 基线")
    parser.add_argument("--json", action="store_true", help="输出不含文件名的 JSON")
    args = parser.parse_args(argv)
    try:
        if os.name != "posix" or not hasattr(os, "O_NOFOLLOW") or not hasattr(os, "O_DIRECTORY"):
            raise NotImplementedError
        count = verify(args.app, args.manifest)
        code, note = 0, "目录与已审基线一致，仍须独立核对签名、授权和归档内容"
    except Rejected as exc:
        code, note, count = 1, str(exc), 0
    except (OSError, NotImplementedError, ValueError, OverflowError):
        code, note, count = 2, "读取或平台能力不足，检查未完成", 0
    if args.json:
        print(json.dumps({"exit": code, "checked_files": count, "summary": note}, ensure_ascii=False))
    else:
        print(("通过" if code == 0 else "阻断" if code == 1 else "未完成") + " · " + note)
    return code


if __name__ == "__main__":
    sys.exit(main())
