# Third-Party Licenses

TrailMate's **release builds** (the `.dmg`) bundle Sparkle, Swift Argument
Parser, a CPython runtime, and a set of Python libraries inside the app. This
file inventories every bundled component and its license. Python package
license text travels in the app bundle's `*.dist-info/` metadata under
`Contents/Resources/PythonResources/python-libs/`; the full notices of Sparkle
and Swift Argument Parser are published upstream with the exact pinned source
packages.

This inventory does not apply to the source repository alone — the bundled
libraries (`PythonResources/`) are assembled at build time by
`packaging/build.sh`, which regenerates this file. It is not hand-edited.

See [`LICENSING.md`](LICENSING.md) for how these combine and why a binary
distribution as a whole is conveyed under GPL-3.0-or-later.

## Native components

| Component | Version | License |
|-----------|---------|---------|
| Sparkle | 2.9.6 | MIT with bundled permissive notices |
| Swift Argument Parser (in the `trailmate` command-line tool) | 1.8.2 | Apache-2.0 WITH Swift-exception |

## Runtime

| Component | Version | License |
|-----------|---------|---------|
| CPython | 3.15.3 | PSF-2.0 (Python Software Foundation License) |
| pip | 26.3.1 | MIT |

## Copyleft components (the ones that determine the aggregate license)

These force the binary aggregate to be GPL-3.0-or-later (GPL), or carry
file-level / weak copyleft obligations (LGPL, MPL). They are bundled
unmodified; corresponding source is each project's upstream tag at the bundled
version (see `LICENSING.md`).

| Package | Version | License |
|---------|---------|---------|
| opack2 | 0.2.0 | **GPL-3.0-or-later** |
| pmd-net-addr | 0.0.3 | **GPL-3.0-or-later** |
| pmd-net-proto | 0.0.3 | **GPL-3.0-or-later** |
| pmd-pytcp | 0.3.9 | **GPL-3.0-or-later** |
| pygnuutils | 0.1.1 | **GPL-3.0-or-later** |
| pyiosbackup | 0.2.4 | **GPL-3.0-or-later** |
| pymobiledevice3 | 11.83.0 | **GPL-3.0-or-later** |
| pylzss | 0.3.9 | LGPL-3.0 |
| certifi | 2026.11.20 | MPL-2.0 |

## Permissive components

All compatible with conveying the aggregate under GPL-3.0-or-later.

| Package | Version | License |
|---------|---------|---------|
| aiofiles | 25.1.0 | Apache-2.0 |
| annotated-doc | 0.0.7 | MIT |
| annotated-types | 0.8.0 | MIT |
| ansilogs | 1.2.0 | MIT |
| anyio | 4.16.0 | MIT |
| apple-compress | 0.2.3 | MIT |
| apple-symbols | 0.0.7 | MIT |
| arrow | 1.4.0 | Apache-2.0 |
| ASGIMiddlewareStaticFile | 0.7.0 | MIT |
| asgiref | 3.14.0 | BSD-3-Clause |
| ASGIWebDAV | 2.4.0 | MIT |
| asn1 | 2.8.0 | BSD-3-Clause |
| asttokens | 3.0.2 | Apache-2.0 |
| bpylist2 | 4.1.1 | MIT |
| bytestruct | 0.3.0 | MIT |
| cffi | 2.1.1 | MIT-0 |
| chardet | 7.7.0 | 0BSD |
| charset-normalizer | 3.5.3 | MIT |
| click | 8.5.1 | BSD-3-Clause |
| construct | 2.10.70 | MIT |
| cryptography | 51.0.1 | Apache-2.0 OR BSD-3-Clause |
| daemonize | 2.5.0 | MIT |
| dataclass-click | 1.0.4 | BSD-3-Clause |
| dataclass-wizard | 1.0.0 | Apache-2.0 |
| defusedxml | 0.7.1 | PSF-2.0 |
| developer_disk_image | 0.4.0 | MIT |
| enum-compat | 0.0.3 | MIT |
| executing | 2.3.0 | MIT |
| fastapi | 0.168.4 | MIT |
| h11 | 0.16.0 | MIT |
| hyperframe | 6.2.1 | MIT |
| idna | 3.22 | BSD-3-Clause |
| ifaddr | 0.2.0 | MIT |
| ioregistry | 0.0.7 | MIT |
| ipsw-parser | 1.14.0 | MIT |
| ipython | 9.19.1 | BSD-3-Clause |
| ipython_pygments_lexers | 1.2.0 | BSD-3-Clause |
| jedi | 0.20.2 | MIT |
| Jinja2 | 3.1.6 | BSD-3-Clause |
| lazy_imports | 1.2.0 | Apache-2.0 |
| loguru | 0.7.3 | MIT |
| markdown-it-py | 4.4.0 | MIT |
| MarkupSafe | 3.0.4 | BSD-3-Clause |
| matplotlib-inline | 0.2.2 | BSD-3-Clause |
| mdurl | 0.1.2 | MIT |
| opentelemetry-api | 1.46.2 | Apache-2.0 |
| packaging | 26.4 | Apache-2.0 OR BSD-2-Clause |
| parso | 0.8.8 | MIT |
| pexpect | 4.9.0 | ISC |
| pillow | 13.0.0 | MIT-CMU |
| prompt_toolkit | 3.0.53 | BSD-3-Clause |
| psutil | 7.2.2 | BSD-3-Clause |
| ptyprocess | 0.7.0 | ISC |
| pure_eval | 0.2.4 | MIT |
| pycparser | 3.12 | BSD-3-Clause |
| pycrashreport | 2.14.0 | MIT |
| pycryptodome | 4.8.0 | BSD-2-Clause AND Unlicense AND MIT |
| pydantic | 2.14.4 | MIT |
| pydantic_core | 2.50.5 | MIT |
| Pygments | 2.21.1 | BSD-2-Clause |
| pyimg4 | 0.8.9 | MIT |
| pykdebugparser | 1.10.2 | MIT |
| python-dateutil | 4.0.0 | Apache-2.0 OR BSD-3-Clause |
| python-dotenv | 1.2.4 | BSD-3-Clause |
| python-pcapng | 2.1.1 | Apache-2.0 |
| pytun-pmd3 | 3.0.3 | MIT (bundled LICENSE; PyPI classifier mislabels it GPLv3) |
| qh3 | 1.9.4 | BSD-3-Clause |
| questionary | 2.1.1 | MIT |
| remotezip2 | 0.0.2 | MIT (bundled LICENSE; License field text mislabels it GPLv3) |
| requests | 2.34.2 | Apache-2.0 |
| rich | 15.0.0 | MIT |
| shellingham | 1.5.4 | ISC |
| stack-data | 0.6.3 | MIT |
| starlette | 1.11.2 | BSD-3-Clause |
| termcolor | 3.4.0 | MIT |
| traitlets | 5.16.1 | BSD-3-Clause |
| typer | 0.29.5 | MIT |
| typer-injector | 0.3.0 | MIT |
| typing-inspection | 0.4.5 | MIT |
| typing_extensions | 4.16.0 | PSF-2.0 |
| tzdata | 2026.6 | Apache-2.0 |
| urllib3 | 2.8.1 | MIT |
| uvicorn | 0.58.0 | BSD-3-Clause |
| wcwidth | 0.9.6 | MIT |
| wsproto | 1.3.2 | MIT |
| xmltodict | 1.1.1 | MIT |

## Components with undeclared licenses

- symbolicator-server 0.7.0

---

*Generated by `packaging/gen-third-party-licenses.py` from the bundled
`*.dist-info/METADATA` of TrailMate's pinned Python environment. Regenerated
on every `packaging/build.sh` run.*
