#!/usr/bin/env python3
"""Parse Unity IL2CPP global-metadata.dat (v29/v31) to inspect game assemblies, types, methods, and fields."""

from __future__ import annotations

import argparse
import json
import struct
import zipfile
from pathlib import Path
from typing import Optional

SECTION_NAMES_V31 = [
    "stringLiterals",
    "stringLiteralData",
    "strings",
    "events",
    "properties",
    "methods",
    "parameterDefaultValues",
    "fieldDefaultValues",
    "fieldAndParameterDefaultValueData",
    "fieldMarshaledSizes",
    "parameters",
    "fields",
    "genericParameters",
    "genericParameterConstraints",
    "genericContainers",
    "nestedTypes",
    "interfaces",
    "vtableMethods",
    "interfaceOffsets",
    "typeDefinitions",
    "images",
    "assemblies",
    "fieldRefs",
    "referencedAssemblies",
    "attributeData",
    "attributeDataRanges",
    "unresolvedIndirectCallParameterTypes",
    "unresolvedIndirectCallParameterRanges",
    "windowsRuntimeTypeNames",
    "windowsRuntimeStrings",
    "exportedTypeDefinitions",
]


def load_metadata_bytes(ipa_path: Optional[str], metadata_path: Optional[str]) -> bytes:
    if metadata_path:
        return Path(metadata_path).read_bytes()
    if ipa_path:
        with zipfile.ZipFile(ipa_path, "r") as zf:
            candidates = [n for n in zf.namelist() if n.endswith("global-metadata.dat")]
            if not candidates:
                raise FileNotFoundError("global-metadata.dat not found inside IPA")
            return zf.read(candidates[0])
    raise ValueError("Provide --ipa or --metadata")


def parse_il2cpp_v31(data: bytes) -> dict:
    magic, version = struct.unpack_from("<II", data, 0)
    if magic != 0xFAB11BAF:
        raise ValueError(f"Unexpected IL2CPP magic: 0x{magic:08x}")
    if version not in (29, 31):
        raise ValueError(f"Unsupported IL2CPP metadata version: {version}")

    sections = {}
    cursor = 8
    for name in SECTION_NAMES_V31:
        off, sz = struct.unpack_from("<II", data, cursor)
        sections[name] = (off, sz)
        cursor += 8

    str_off, str_sz = sections["strings"]
    str_pool = data[str_off : str_off + str_sz]

    def read_str(idx: int) -> str:
        if idx < 0 or idx >= len(str_pool):
            return ""
        end = str_pool.find(b"\x00", idx)
        if end == -1:
            end = len(str_pool)
        return str_pool[idx:end].decode("utf-8", errors="replace")

    # v31 fixed widths = 4 bytes: typeDefSize = 68 + 4*4 + 4 = 88 bytes
    # images = 32 + 2*4 = 40 bytes
    # methods = 16 + 4 + 4 + 4 + 4 + 4 = 36 bytes
    # fields = 8 + 4 = 12 bytes
    type_def_size = 88
    image_size = 40
    method_size = 36
    field_size = 12

    img_off, img_sz = sections["images"]
    td_off, td_sz = sections["typeDefinitions"]
    m_off, m_sz = sections["methods"]
    f_off, f_sz = sections["fields"]

    image_count = img_sz // image_size
    type_count = td_sz // type_def_size
    method_count = m_sz // method_size
    field_count = f_sz // field_size

    images = []
    for i in range(image_count):
        at = img_off + i * image_size
        name_idx = struct.unpack_from("<i", data, at)[0]
        type_start, type_cnt = struct.unpack_from("<iI", data, at + 8)
        images.append({
            "name": read_str(name_idx),
            "type_start": type_start,
            "type_count": type_cnt,
        })

    methods = []
    for i in range(method_count):
        at = m_off + i * method_size
        # v31: nameIndex(i32), declaringType(i32), returnType(i32), returnParameterToken(u32),
        # parameterStart(i32), genericContainerIndex(i32), token(u32), flags(u16), iflags(u16), slot(u16), paramCount(u16)
        name_idx, decl_type, ret_type, _, _, _, _, flags, _, _, param_cnt = struct.unpack_from(
            "<iiiIiiIHHHH", data, at
        )
        methods.append({
            "name": read_str(name_idx),
            "decl_type": decl_type,
            "param_count": param_cnt,
            "flags": flags,
        })

    fields = []
    for i in range(field_count):
        at = f_off + i * field_size
        name_idx = struct.unpack_from("<i", data, at)[0]
        fields.append({"name": read_str(name_idx)})

    types = []
    for i in range(type_count):
        at = td_off + i * type_def_size
        name_idx, ns_idx = struct.unpack_from("<ii", data, at)
        # starts = at + 12 + 4*4 + 4 = at + 32
        starts = at + 32
        field_start, method_start = struct.unpack_from("<ii", data, starts)
        counts_at = starts + 32
        method_cnt, _, field_cnt = struct.unpack_from("<HHH", data, counts_at)
        types.append({
            "index": i,
            "name": read_str(name_idx),
            "namespace": read_str(ns_idx),
            "field_start": field_start,
            "field_count": field_cnt,
            "method_start": method_start,
            "method_count": method_cnt,
        })

    return {
        "version": version,
        "counts": {
            "images": image_count,
            "types": type_count,
            "methods": method_count,
            "fields": field_count,
        },
        "images": images,
        "types": types,
        "methods": methods,
        "fields": fields,
    }


def main() -> None:
    parser = argparse.ArgumentParser(description="Inspect Travel Town IL2CPP v31 global-metadata.dat")
    parser.add_argument("--ipa", help="Path to decrypted .ipa file")
    parser.add_argument("--metadata", help="Path to global-metadata.dat")
    parser.add_argument("--assembly", action="append", default=[], help="Filter by assembly image name (repeatable)")
    parser.add_argument("--query", default="", help="Substring filter for type/namespace/method names")
    parser.add_argument("--limit", type=int, default=60, help="Max matching types to print")
    parser.add_argument("--json-out", help="Write full filtered report to JSON file")
    args = parser.parse_args()

    raw = load_metadata_bytes(args.ipa, args.metadata)
    parsed = parse_il2cpp_v31(raw)

    target_assemblies = set(args.assembly)
    matched_types = []
    for img in parsed["images"]:
        if target_assemblies and img["name"] not in target_assemblies:
            continue
        start = img["type_start"]
        end = start + img["type_count"]
        for t in parsed["types"][start:end]:
            full_name = f"{t['namespace']}.{t['name']}" if t["namespace"] else t["name"]
            if args.query and args.query.lower() not in full_name.lower():
                continue
            m_list = [
                f"{m['name']}({m['param_count']})"
                for m in parsed["methods"][t["method_start"] : t["method_start"] + t["method_count"]]
                if not m["name"].startswith("<")
            ]
            f_list = [
                fld["name"]
                for fld in parsed["fields"][t["field_start"] : t["field_start"] + t["field_count"]]
                if not fld["name"].startswith("<")
            ]
            matched_types.append({
                "assembly": img["name"],
                "full_name": full_name,
                "methods": m_list[:25],
                "fields": f_list[:25],
            })

    result = {
        "version": parsed["version"],
        "counts": parsed["counts"],
        "matched_count": len(matched_types),
        "types": matched_types[: args.limit],
    }

    if args.json_out:
        Path(args.json_out).write_text(json.dumps(result, indent=2, ensure_ascii=False))
    print(json.dumps(result, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
