# -*- coding: utf-8 -*-
"""Whisper Pro HAP 本地签名工具（凭据运行时从 build-profile.json5 解析，不落盘、不回显）。

用法：python tools/sign_hap.py <in.hap> <out.hap>
与项目既有交付流程一致：口令保存在 gitignore 的 build-profile.json5 中，
本脚本只把它传给 hap-sign-tool 进程，不写入任何文件或日志。
"""
import json
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
SIGN_TOOL = pathlib.Path(
    r'C:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\toolchains\lib\hap-sign-tool.jar')
JAVA = pathlib.Path(r'C:\Program Files\Huawei\DevEco Studio\jbr\bin\java.exe')


def load_signing_config():
    text = (ROOT / 'build-profile.json5').read_text(encoding='utf-8')
    # 去注释后按 JSON5 宽松解析签名段
    no_comments = re.sub(r'//[^\n]*', '', text)
    mat = re.search(r'"material"\s*:\s*\{([^}]*)\}', no_comments)
    if not mat:
        raise SystemExit('signingConfigs.material not found in build-profile.json5')
    body = mat.group(1)

    def field(name):
        m = re.search(r'"%s"\s*:\s*"([^"]+)"' % name, body)
        return m.group(1) if m else None

    return {
        'keystoreFile': field('storeFile'),
        'keystorePwd': field('storePassword'),
        'keyAlias': field('keyAlias'),
        'keyPwd': field('keyPassword'),
        'profileFile': field('profile'),
        'appCertFile': field('certpath'),
    }


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    cfg = load_signing_config()
    missing = [k for k, v in cfg.items() if not v]
    if missing:
        raise SystemExit('missing signing fields: %s' % missing)
    cmd = [str(JAVA), '-jar', str(SIGN_TOOL), 'sign-app', '-mode', 'localSign',
           '-signAlg', 'SHA256withECDSA']
    for k, v in cfg.items():
        cmd += ['-' + k, v]
    cmd += ['-inFile', sys.argv[1], '-outFile', sys.argv[2]]
    r = subprocess.run(cmd, capture_output=True, text=True)
    out = (r.stdout or '') + (r.stderr or '')
    tail = '\n'.join(out.strip().splitlines()[-6:])
    if r.returncode != 0:
        print('SIGN FAILED rc=%s\n%s' % (r.returncode, tail))
        sys.exit(r.returncode)
    size = pathlib.Path(sys.argv[2]).stat().st_size
    print('SIGN OK -> %s (%s bytes)' % (sys.argv[2], size))


if __name__ == '__main__':
    main()
