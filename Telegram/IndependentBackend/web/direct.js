/* DesktopChat paired text. The server transports TL bytes, not JSON posts. */
(() => {
  'use strict';
  const GET_DIALOGS = 0xa0f4cb4f, DIALOGS = 0x2dfdd993, DIALOG = 0xfc89f7f3;
  const GET_HISTORY = 0x4423e6c5, HISTORY = 0x1d73e7ea, PAGE = 0x5f206716;
  const READ = 0x0e306d3a, AFFECTED = 0x84d19185, SEND = 0xfef48f62, SENT = 0x9015e101;
  const INPUT_PEER = 0xdde8a54c, EMPTY_PEER = 0x7f3b18ea, PEER = 0x59511722;
  const VECTOR = 0x1cb5c415, USER = 0xb1b8cc83, MESSAGE = 0x7600b9d3, NOTIFY = 0x99622c0c;
  const LIMIT = 30;
  const encoder = new TextEncoder();
  const decoder = new TextDecoder('utf-8', {fatal: true, ignoreBOM: true});
  const check = (ok, reason = 'Invalid direct message.') => {
    if (!ok) throw new Error(reason);
  };
  const hex = bytes => window.sodium.to_hex(bytes);
  const hash = bytes => hex(window.sodium.crypto_hash_sha256(bytes));
  const ref = actor => actor === 101 ? 90000000001 : 90000000002;
  function join(...parts) {
    const out = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
    let pos = 0;
    for (const part of parts) { out.set(part, pos); pos += part.length; }
    return out;
  }
  function words(...values) {
    const view = new DataView(new ArrayBuffer(4 * values.length));
    values.forEach((value, i) => view.setUint32(i * 4, value, true));
    return new Uint8Array(view.buffer);
  }
  // Only small fixed peer IDs and references are converted to Numbers.
  // Preserve random_id as eight bytes, including its sign bit.
  const long = n => words(n, Math.floor(n / 4294967296));
  const peer = actor => join(words(INPUT_PEER), long(303 - actor), long(ref(actor)));
  function string(text) {
    const data = encoder.encode(text), n = data.length;
    const prefix = n < 254 ? Uint8Array.of(n) : Uint8Array.of(254, n, n >> 8, n >> 16);
    return join(prefix, data, new Uint8Array((-(prefix.length + n)) & 3));
  }
  function validateText(text) {
    check(typeof text === 'string' && text.trim() && [...text].length <= 4096 &&
          decoder.decode(encoder.encode(text)) === text, 'Enter 1 to 4096 characters.');
  }
  function remember(map, key, value, capacity) {
    map.delete(key);
    map.set(key, value);
    if (map.size > capacity) map.delete(map.keys().next().value);
  }

  class Reader {
    constructor(bytes) {
      this.bytes = bytes;
      this.view = new DataView(bytes.buffer, bytes.byteOffset, bytes.length);
      this.pos = 0;
    }
    take(n) {
      const start = this.pos;
      check(n >= 0 && start + n <= this.bytes.length);
      this.pos += n;
      return this.bytes.subarray(start, this.pos);
    }
    word() {
      const start = this.pos;
      this.take(4);
      return this.view.getUint32(start, true);
    }
    expect(value) { check(this.word() === value); }
    long(value) { this.expect(value >>> 0); this.expect(Math.floor(value / 4294967296)); }
    number(min = 0, max = 0x7fffffff) {
      const n = this.word();
      check(n >= min && n <= max);
      return n;
    }
    vector(max) { this.expect(VECTOR); return this.number(0, max); }
    peer(id) { this.expect(PEER); this.long(id); }
    text(max) {
      let n = this.take(1)[0];
      check(n !== 255);
      if (n === 254) {
        const a = this.take(3);
        n = a[0] + a[1] * 256 + a[2] * 65536;
        check(n >= 254);
      }
      check(n <= max);
      const text = decoder.decode(this.take(n));
      check(this.take((-this.pos) & 3).every(x => x === 0));
      return text;
    }
    end() { check(this.pos === this.bytes.length); }
  }

  class DirectChat {
    constructor(me, keys, api) {
      check((me.actor === 101 || me.actor === 202) && me.username === keys.username &&
            me.other && me.other !== me.username && me.peer_key &&
            keys.contacts.get(me.other) === me.peer_key, 'Check your paired contact.');
      this.actor = me.actor;
      this.other = 303 - me.actor;
      this.name = me.username;
      this.contact = me.other;
      this.keys = keys;
      this.api = api;
      this.pending = new Map();
      this.seen = new Map();
      this.sending = null;
    }

    async rpc(...parts) {
      const body = hex(join(...parts));
      check(body.length <= 65531);
      const {reply} = await this.api('rpc', {body});
      check(typeof reply === 'string' && reply.startsWith('OK ') &&
            reply.length <= 7 * 1024 * 1024, 'Direct chat request failed.');
      const data = reply.slice(3);
      check(data.length % 8 === 0 && /^[0-9a-f]+$/i.test(data));
      return new Reader(window.sodium.from_hex(data));
    }

    users(r) {
      check(r.vector(2) === 2);
      const remaining = new Set([this.actor, this.other]);
      for (let i = 0; i < 2; i++) {
        r.expect(USER);
        const flags = r.word();
        r.expect(0x10);
        const id = r.word();
        r.expect(0);
        check(remaining.delete(id) && flags === (id === this.actor ? 0x40a : 0x180b));
        if (id !== this.actor) r.long(ref(this.actor));
        r.text(128);
        check(r.text(24) === (id === this.actor ? this.name : this.contact));
      }
      r.end();
    }

    message(r) {
      r.expect(MESSAGE);
      const flags = r.word();
      check((flags & ~(2 | 8192)) === 256);
      r.expect(0);
      const id = r.number(1);
      const outgoing = !!(flags & 2), source = outgoing ? this.actor : this.other;
      r.peer(source);
      r.peer(this.other);
      const date = r.number(), envelope = r.text(32720);
      check(envelope.startsWith('E2.'));
      const sealed = envelope.slice(3);
      const bytes = window.sodium.from_base64(sealed, window.sodium.base64_variants.ORIGINAL);
      check(bytes.length > 222 && bytes[68] === 0 && bytes[69] === 1);
      return {id, date, source, flags, sealed};
    }

    async open({id, date, source, flags, sealed}) {
      const outgoing = source === this.actor;
      const sender = outgoing ? this.name : this.contact;
      const clear = await this.keys.open('direct', sealed, sender);
      try {
        const r = new Reader(clear);
        check(r.text(24) === (outgoing ? this.contact : this.name));
        r.expect(SEND);
        const original = r.word();
        check(!(original & ~0xe2) && !!(original & 32) === !!(flags & 8192));
        r.expect(INPUT_PEER);
        r.long(303 - source);
        r.long(ref(source));
        const text = r.text(16384);
        validateText(text);
        const nonce = sender + ':' + hex(r.take(8));
        r.end();
        const identity = id + ':' + hash(encoder.encode(sealed));
        check(!this.seen.has(nonce) || this.seen.get(nonce) === identity);
        remember(this.seen, nonce, identity, 256);
        return {id, date, sender, text};
      } finally { window.sodium.memzero(clear); }
    }

    async summary() {
      const r = await this.rpc(words(GET_DIALOGS, 0, 0, 0, EMPTY_PEER, 1, 0, 0));
      r.expect(DIALOGS);
      r.expect(0);
      if (!r.vector(1)) {
        r.vector(0); r.vector(0); r.vector(0); r.end();
        return {last: 0, unread: 0, sender: ''};
      }
      r.expect(DIALOG);
      check([0, 4].includes(r.word()));
      r.peer(this.other);
      const last = r.number();
      r.number(); r.number();
      const unread = r.number(0, last);
      r.number(); r.number(); r.number();
      r.expect(NOTIFY); r.expect(0);
      check(r.vector(1) === Number(last !== 0));
      const top = last ? this.message(r) : null;
      r.vector(0);
      this.users(r);
      if (!top) return {last, unread, sender: ''};
      check(top.id === last);
      const {sender, date, text} = await this.open(top);
      return {last, unread, sender, date, text};
    }

    async history(before = 0) {
      check(Number.isInteger(before) && before >= 0 && before <= 0x7fffffff);
      // One lookahead row makes pagination exact on both full and partial pages.
      const r = await this.rpc(words(GET_HISTORY), peer(this.actor),
        words(before, 0, 0, LIMIT + 1, 0, 0, 0, 0));
      const kind = r.word();
      check(kind === PAGE || kind === HISTORY);
      let total;
      if (kind === PAGE) { r.expect(0); total = r.number(); }
      const count = r.vector(LIMIT + 1);
      check(total === undefined || total >= count);
      const rows = [];
      let upper = before || 0x80000000;
      for (let i = 0; i < count; i++) {
        const row = this.message(r);
        check(row.id < upper);
        upper = row.id;
        if (i < LIMIT) rows.push(row);
      }
      r.vector(0); r.vector(0);
      this.users(r);
      const posts = [];
      for (const row of rows.reverse()) posts.push(await this.open(row));
      return {posts, more: count > LIMIT};
    }

    async send(text) {
      validateText(text);
      const key = hash(encoder.encode(text));
      if (this.sending) {
        check(this.sending.key === key, 'A direct message is still being sent.');
        return this.sending.promise;
      }
      const promise = this.deliver(key, text);
      this.sending = {key, promise};
      try { return await promise; } finally { this.sending = null; }
    }

    async deliver(key, text) {
      let request = this.pending.get(key);
      if (!request) {
        const {bundles} = await this.api('claim', {space: '0', amount: '1'});
        const prefix = join(words(SEND, 0), peer(this.actor));
        const rid = window.sodium.randombytes_buf(8);
        const clear = join(string(this.contact), prefix, string(text), rid);
        let sealed;
        try { sealed = await this.keys.seal('direct', clear, [this.contact], bundles); }
        finally { window.sodium.memzero(clear); }
        check(sealed.length + 3 <= 32720);
        request = join(prefix, string('E2.' + sealed), rid);
        // An interrupted reply may follow a committed write. Retry the identical
        // ciphertext and random_id without claiming or spending another prekey.
        remember(this.pending, key, request, 32);
      }
      const r = await this.rpc(request);
      r.expect(SENT); r.expect(2);
      const id = r.number(1);
      r.number(1); r.expect(1); r.number(); r.end();
      this.pending.delete(key);
      return id;
    }

    async read(through) {
      check(Number.isInteger(through) && through >= 0 && through <= 0x7fffffff);
      const r = await this.rpc(words(READ), peer(this.actor), words(through));
      r.expect(AFFECTED);
      r.number(1); r.number(0, 1); r.end();
    }
  }
  window.DirectChat = DirectChat;
})();
