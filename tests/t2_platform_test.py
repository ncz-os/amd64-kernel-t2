#!/usr/bin/env python3
"""Check driver behavior from patch 1004 using a host C compiler."""

import os
from pathlib import Path
import re
import shlex
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[1]
PATCH = ROOT / "patches/1004-Add-Apple-T2-platform-modules.patch"


def function(source, name):
    return re.search(
        rf"^static [^\n]*\b{name}\([^{{]*{{\n.*?^}}",
        source, re.MULTILINE | re.DOTALL,
    ).group()


def main():
    patch = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else PATCH
    with tempfile.TemporaryDirectory(prefix="t2-platform-") as tmp:
        work = Path(tmp)
        subprocess.run(
            ["git", "apply", "--include=drivers/staging/t2-apple/*", str(patch)],
            cwd=work, check=True,
            env={**os.environ, "GIT_CEILING_DIRECTORIES": str(work.parent.resolve())},
        )
        modules = work / "drivers/staging/t2-apple"
        smc = (modules / "t2smc.c").read_text()
        gmux = (modules / "t2gmux.c").read_text()

        # Check the validation order directly in the driver source.
        cache_lookup = function(smc, "t2smc_get_entry_by_index")
        cache_guard = re.search(
            r"if \(index < 0 \|\| index >= t2->key_count\)"
            r"\s+return ERR_PTR\(-EINVAL\);", cache_lookup,
        )
        cache_reads = list(re.finditer(r"if \((.*cache->valid.*)\)", cache_lookup))
        cache_publish = re.search(r"smp_store_release\(&cache->valid, true\);", cache_lookup)
        gmux_probe = function(gmux, "gmux_probe")
        gmux_lookups = re.findall(
            r"res = pnp_get_resource\([^;]+;\s*(if \(!res\)\s+return -ENXIO;)?",
            gmux_probe,
        )
        checks = {
            "SMC cache validates the index before accessing the entry": (
                cache_guard is not None
                and cache_guard.end() < cache_lookup.index("&t2->cache[index]")
            ),
            "SMC cache acquires the published entry before reading it": (
                bool(cache_reads)
                and all(
                    match[1] == "smp_load_acquire(&cache->valid)"
                    or match.start() > cache_lookup.index("mutex_lock(&t2->mutex)")
                    for match in cache_reads
                )
            ),
            "SMC cache publishes a complete entry with release ordering": (
                cache_publish is not None
                and cache_lookup.index("memcpy(cache->key,") < cache_publish.start()
                and cache_lookup.index("ret = iomem_get_key_info(") < cache_publish.start()
                and cache_publish.end() < cache_lookup.index("mutex_unlock(&t2->mutex)")
            ),
            "gmux checks each resource lookup before using the resource": (
                bool(gmux_lookups) and all(gmux_lookups)
            ),
        }
        for name, passed in checks.items():
            print(f"{'ok' if passed else 'FAIL'} {name}", flush=True)

        constants = re.findall(
            r"^#define (?:FLOAT_TYPE|T2SMC_PLIMIT_\w+GPU\w*"
            r"_STEPS|T2SMC_CPU_\w+_STATES|T2SMC_SHUTDOWN_\w+|T2SMC_CAUSE_\w+"
            r"|T2SMC_MAX_FANS)\s+[^\n]+",
            smc, re.MULTILINE,
        )
        key_macro = re.search(r"^#define T2SMC_KEY\([^\n]+\n[^\n]+", smc, re.MULTILINE)
        (work / "t2_platform_constants.h").write_text("\n".join([*constants, key_macro[0]]) + "\n")
        functions = (
            "t2smc_hex_digit", "t2smc_fixed_point_bits", "t2smc_is_int_type", "t2smc_read_scaled",
            "float_to_u32", "u32_to_float", "t2smc_read_fan",
            "t2smc_gpu_steps_key", "t2smc_log_shutdown_cause",
            "t2smc_str_to_key", "t2smc_key_write_denied",
        )
        fan_formats = re.search(
            r"^static const char \*const fan_speed_fmt\[\] = {.*?^};",
            smc, re.MULTILINE | re.DOTALL,
        )[0]
        driver = "\n\n".join([fan_formats, *(function(smc, name) for name in functions)])
        (work / "t2_platform_functions.h").write_text(driver + "\n")

        binary = work / "t2-platform-test"
        subprocess.run(
            shlex.split(os.environ.get("CC", "cc"))
            + ["-std=gnu11", "-Wall", "-Wextra", "-Werror",
               "-Wno-sign-compare", "-O2",
               "-I", str(work), "-I", str(modules), str(ROOT / "tests/t2_platform_test.c"),
               "-o", str(binary)],
            check=True,
        )
        result = subprocess.run([str(binary)], check=False)
        return int(not all(checks.values()) or result.returncode != 0)


if __name__ == "__main__":
    sys.exit(main())
