/* DesktopChat DCE2 interoperability. Only libsodium performs cryptographic operations. */
(() => {
  'use strict';
  let s;
  const profiles = new Set();
  const check = (ok, msg = 'Cannot authenticate this message.') => {
    if (!ok) throw new Error(msg);
  };
  const user = name => {
    check(typeof name === 'string' && /^[a-z][a-z0-9_]{3,23}$/.test(name), 'Invalid username.');
    return name;
  };
  function join(...parts) {
    const bytes = new Uint8Array(parts.reduce((sum, part) => sum + part.length, 0));
    let at = 0;
    for (const part of parts) { bytes.set(part, at); at += part.length; }
    return bytes;
  }
  const text = value => s.from_string(value);
  const hex = bytes => s.to_hex(bytes);
  const sha = bytes => s.crypto_hash_sha256(bytes);
  const wipe = bytes => { if (bytes) s.memzero(bytes); };
  function unhex(value, size = 32) {
    check(typeof value === 'string' && value.length === size * 2 && /^[a-f0-9]+$/.test(value));
    return s.from_hex(value);
  }
  const b64 = bytes => s.to_base64(bytes, s.base64_variants.ORIGINAL);
  function decode(value) {
    check(typeof value === 'string' && value.length % 4 === 0);
    const bytes = s.from_base64(value, s.base64_variants.ORIGINAL);
    check(b64(bytes) === value);
    return bytes;
  }
  function domain(context, sender) {
    check(typeof context === 'string' && context.length <= 256 && !context.includes('\0'));
    return text('DesktopChat/v2\0' + user(sender) + '\0' + context + '\0');
  }
  const prekey = (name, pk) => join(text('DesktopChat/prekey/v2\0' + user(name) + '\0'), pk);
  function encrypt(key, bytes) {
    const nonce = s.randombytes_buf(24);
    return join(nonce, s.crypto_secretbox_easy(bytes, nonce, key));
  }
  function decrypt(key, bytes) {
    check(bytes.length >= 40);
    return s.crypto_secretbox_open_easy(bytes.subarray(24), bytes.subarray(0, 24), key);
  }
  function verify(publicHex, data, signature) {
    check(s.crypto_sign_verify_detached(signature, data, unhex(publicHex)));
  }

  class MobileKeys {
    static async create(namespace, username, passphrase, register) {
      await window.sodium.ready;
      s = window.sodium;
      user(username);
      check(typeof namespace === 'string' && namespace.length > 0, 'Missing server.');
      check(typeof passphrase === 'string' && [...passphrase].length >= 15 &&
            [...passphrase].length <= 128, 'Use a passphrase of 15 to 128 characters.');
      const id = hex(sha(text(JSON.stringify(['DesktopChat/mobile/v2', namespace, username]))));
      check(!profiles.has(id), 'This profile is already unlocked.');
      profiles.add(id);
      const keys = new MobileKeys();
      keys.id = id;
      keys.username = username;
      keys.consumed = 0;
      keys.queue = Promise.resolve();
      keys.vault = 'identity-' + id;
      const password = text(passphrase);
      try {
        const raw = await window.native('load', {key: keys.vault});
        check(raw !== null || register === true, 'No identity for this account on this device.');
        const record = raw === null ? null : decode(raw);
        check(!record || record.length >= 56, 'Invalid identity record.');
        keys.salt = record ? record.slice(0, 16) : s.randombytes_buf(16);
        keys.local = s.crypto_pwhash(32, password, keys.salt, s.crypto_pwhash_OPSLIMIT_INTERACTIVE,
          s.crypto_pwhash_MEMLIMIT_INTERACTIVE, s.crypto_pwhash_ALG_ARGON2ID13);
        let state;
        if (record) {
          let clear;
          try {
            clear = decrypt(keys.local, record.subarray(16));
            state = JSON.parse(s.to_string(clear));
            check(state.id === id && state.version === 2);
          } catch {
            throw new Error('Cannot unlock the existing identity. Check your passphrase.');
          } finally { wipe(clear); }
        }
        keys.seed = state ? unhex(state.seed) : s.randombytes_buf(32);
        const identity = s.crypto_sign_seed_keypair(keys.seed);
        keys.secret = identity.privateKey;
        keys.public = hex(identity.publicKey);
        keys.contacts = new Map(state ? state.contacts : [[username, keys.public]]);
        check(keys.contacts.get(username) === keys.public, 'Identity mismatch.');
        keys.pending = new Map(state ? state.pending.map(([pk, sk]) => [pk, unhex(sk)]) : []);
        keys.used = new Set(state ? state.used : []);
        const login = join(text('DesktopChat/login/v2\0' + username + '\0'), password);
        try { keys.password = hex(sha(login)); } finally { wipe(login); }
        // Persist before registration. A network retry must reuse this exact identity.
        if (!record) await keys.persist();
        return keys;
      } catch (error) {
        keys.destroy();
        throw error;
      } finally { wipe(password); }
    }

    live() { check(!this.closed, 'The profile is locked.'); }

    // Serialize history consumption, replenishment and pin updates across live requests.
    serial(fn) {
      const result = this.queue.then(async () => {
        this.live();
        const value = await fn();
        this.live();
        return value;
      });
      this.queue = result.then(() => {}, () => {});
      return result;
    }

    async persist() {
      this.live();
      const state = text(JSON.stringify({
        version: 2, id: this.id, seed: hex(this.seed), contacts: [...this.contacts],
        pending: [...this.pending].map(([pk, sk]) => [pk, hex(sk)]), used: [...this.used]
      }));
      try {
        const value = b64(join(this.salt, encrypt(this.local, state)));
        await window.native('save', {key: this.vault, value});
        this.live();
      } catch (error) {
        this.destroy();
        throw error;
      } finally { wipe(state); }
    }

    pin(name, publicHex) {
      return this.serial(async () => {
        user(name);
        if (this.contacts.has(name)) {
          check(this.contacts.get(name) === publicHex, 'Contact identity changed.');
          return;
        }
        s.crypto_sign_ed25519_pk_to_curve25519(unhex(publicHex));
        check(![...this.contacts.values()].includes(publicHex), 'Duplicate identity.');
        this.contacts.set(name, publicHex);
        await this.persist();
      });
    }

    fingerprint(name) {
      this.live();
      return hex(sha(unhex(this.contacts.get(user(name))))).toUpperCase();
    }

    generate(count) {
      return this.serial(async () => {
        check(Number.isInteger(count) && count >= 1 && count <= 128, 'Invalid key count.');
        const bundle = [];
        for (let i = 0; i < count; i++) {
          const pair = s.crypto_box_keypair();
          const pk = hex(pair.publicKey);
          check(!this.pending.has(pk));
          this.pending.set(pk, pair.privateKey);
          const signature = s.crypto_sign_detached(prekey(this.username, pair.publicKey), this.secret);
          bundle.push([pk, hex(signature)]);
        }
        await this.persist();
        return bundle;
      });
    }

    async remember(digest, clear) {
      const record = join(digest, clear);
      try {
        const value = b64(encrypt(this.local, record));
        await window.native('save', {key: this.id + '-' + hex(digest), value});
        this.live();
      } finally { wipe(record); }
    }

    seal(context, bytes, recipients, bundles, index = 0) {
      return this.serial(async () => {
        check(bytes instanceof Uint8Array && bytes.length <= 524288);
        check(Array.isArray(recipients) && bundles && typeof bundles === 'object' &&
              !Array.isArray(bundles) && (index === 0 || index === 1));
        const names = [...new Set(recipients.map(user))].filter(n => n !== this.username).sort();
        check(names.length <= 255 && names.length === Object.keys(bundles).length &&
              names.every(name => Object.prototype.hasOwnProperty.call(bundles, name)),
              'Recipient list changed.');
        const key = s.randombytes_buf(32);
        const used = new Set();
        try {
          const entries = names.map(name => {
            const entry = bundles[name][index];
            check(Array.isArray(entry) && entry.length === 2, 'Missing one-time key.');
            const pk = unhex(entry[0]);
            verify(this.contacts.get(name), prekey(name, pk), unhex(entry[1], 64));
            check(!this.used.has(entry[0]) && !used.has(entry[0]), 'One-time key already used.');
            used.add(entry[0]);
            return join(pk, s.crypto_box_seal(key, pk));
          });
          const body = join(text('DCE2'), Uint8Array.of(0, names.length), ...entries, encrypt(key, bytes));
          const signed = join(domain(context, this.username), body);
          const packet = b64(join(s.crypto_sign_detached(signed, this.secret), body));
          for (const pk of used) this.used.add(pk);
          if (used.size) await this.persist();
          await this.remember(sha(signed), bytes);
          return packet;
        } finally { wipe(key); }
      });
    }

    open(context, ciphertext, sender) {
      return this.serial(async () => {
        check(typeof ciphertext === 'string' && ciphertext.length <= 740000);
        const packet = decode(ciphertext);
        check(packet.length >= 110 && s.to_string(packet.subarray(64, 68)) === 'DCE2');
        const count = (packet[68] << 8) + packet[69];
        const end = 70 + count * 112;
        check(count <= 255 && packet.length >= end + 40 && packet.length <= end + 524328);
        const signed = join(domain(context, sender), packet.subarray(64));
        verify(this.contacts.get(sender), signed, packet.subarray(0, 64));
        const digest = sha(signed);
        const saved = await window.native('load', {key: this.id + '-' + hex(digest)});
        this.live();
        let selected = null;
        for (let i = 70; i < end; i += 112) {
          const pk = hex(packet.subarray(i, i + 32));
          if (this.pending.has(pk)) {
            check(selected === null);
            selected = {pk, start: i};
          }
        }
        let clear;
        if (saved !== null) {
          const record = decrypt(this.local, decode(saved));
          try {
            check(record.length >= 32 && s.memcmp(record.subarray(0, 32), digest));
            clear = record.slice(32);
          } finally { wipe(record); }
        } else {
          check(selected, 'No local history or one-time key for this message.');
          const {pk, start} = selected;
          const wrapped = packet.subarray(start + 32, start + 112);
          const key = s.crypto_box_seal_open(wrapped, unhex(pk), this.pending.get(pk));
          try { clear = decrypt(key, packet.subarray(end)); } finally { wipe(key); }
          // Store a separate local copy before retiring the one-time secret.
          await this.remember(digest, clear);
        }
        // Also completes retirement after a crash between the two durable writes.
        if (selected) {
          wipe(this.pending.get(selected.pk));
          this.pending.delete(selected.pk);
          await this.persist();
          this.consumed++;
        }
        return clear;
      });
    }

    destroy() {
      if (this.closed) return;
      this.closed = true;
      profiles.delete(this.id);
      wipe(this.seed);
      wipe(this.secret);
      wipe(this.local);
      if (this.pending) for (const key of this.pending.values()) wipe(key);
      this.pending?.clear();
      this.contacts?.clear();
      this.used?.clear();
      this.password = this.secret = this.local = this.seed = null;
    }
  }

  window.MobileKeys = MobileKeys;
})();
