"""Prints "<seed> <sealed>": the Telegram credentials in config.json, sealed
the way AppConfig.unseal opens them, with a fresh random seed. Used by the
public build scripts; nothing of the credentials is printed in plain text."""
import json
import secrets

j = json.load(open('config.json'))
text = '%d:%s' % (int(j['TG_API_ID']), str(j['TG_API_HASH']).strip())
seed = secrets.randbits(31) | 1
state, out = seed, []
for b in text.encode():
    state ^= (state << 13) & 0xFFFFFFFF
    state ^= state >> 17
    state ^= (state << 5) & 0xFFFFFFFF
    out.append('%02x' % (b ^ (state & 0xFF)))
print(seed, ''.join(out))
