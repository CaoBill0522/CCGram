"""Usage: check_no_credentials.py <package> <bundled config.json inside it>
Fails if the api_hash in config.json is anywhere in the package (an .apk or
.ipa, or a folder such as an .xcarchive) as plain text, or if the bundled
config.json carries the id or a hash. Packages are read in place: unpacked on
a Mac, names that differ only in case would collide."""
import json
import os
import sys
import zipfile

package, bundled_name = sys.argv[1], sys.argv[2]
mine = json.load(open('config.json'))
hash_, id_ = str(mine['TG_API_HASH']).strip().encode(), str(mine['TG_API_ID'])
if os.path.isdir(package):
    found = []
    for top, _, names in os.walk(package):
        for n in names:
            path = os.path.join(top, n)
            if os.path.isfile(path) and not os.path.islink(path):
                with open(path, 'rb') as f:
                    if hash_ in f.read():
                        found.append(path)
    with open(os.path.join(package, bundled_name)) as f:
        bundled = json.load(f)
else:
    with zipfile.ZipFile(package) as z:
        found = [n for n in z.namelist() if not n.endswith('/') and hash_ in z.read(n)]
        bundled = json.loads(z.read(bundled_name))
if found or str(bundled.get('TG_API_ID')) == id_ or bundled.get('TG_API_HASH'):
    sys.exit('the credentials are still in the package: not handing it out')
