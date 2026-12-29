// Independent Chat native clients. This local document has no UI or network privileges.
// All wire traffic goes through the platform's certificate-pinned transport.
(() => {
  'use strict';
  const enc = new TextEncoder(), dec = new TextDecoder('utf-8', {fatal:true});
  const page = Array.from(crypto.getRandomValues(new Uint32Array(4)), n => n.toString(16)).join('-');
  const pending = new Map();
  let next = 0, session = null, queue = Promise.resolve();
  class ClientError extends Error {}
  class SessionExpired extends ClientError {}
  function lock() {
    const previous = session;
    session = null;
    if (!previous) return;
    previous.keys.destroy();
    previous.drafts.clear();
    previous.photos.clear();
    previous.previews.clear();
    previous.summary = null;
    previous.direct = null;
    previous.token = null;
  }
  function requireValue(test, message = 'Invalid response from the chat service.') {
    if (!test) throw new ClientError(message);
  }
  const integer = (n, min = 0) => Number.isSafeInteger(n) && n >= min;
  const validUser = s => typeof s === 'string' && /^[a-z][a-z0-9_]{3,23}$/.test(s);
  const validCode = s => typeof s === 'string' && /^[A-Za-z0-9_-]{43}$/.test(s);
  const hash = s => sodium.to_hex(sodium.crypto_hash_sha256(enc.encode(s)));
  const uuid = () => 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, c => {
    const n = crypto.getRandomValues(new Uint8Array(1))[0] & 15;
    return (c === 'x' ? n : (n & 3) | 8).toString(16);
  });
  function emit(event) {
    if (window.Android) window.Android.postMessage(JSON.stringify(event));
    else window.webkit.messageHandlers.native.postMessage(event);
  }
  window.nativeReply = (id, ok, value) => {
    const item = pending.get(id);
    if (!item) return;
    pending.delete(id);
    clearTimeout(item.timer);
    if (ok) item.resolve(value);
    else item.reject(new ClientError(item.error));
  };
  window.native = (action, fields = {}) => new Promise((resolve, reject) => {
    const id = page + '-' + (++next);
    const timer = setTimeout(() => window.nativeReply(id, false), 32000);
    const error = action === 'request'
      ? 'Could not reach Independent Chat. Check your network and try again.'
      : 'Device storage is unavailable. Keep your original app data.';
    pending.set(id, {resolve, reject, timer, error});
    try { emit({id, action, ...fields}); }
    catch { window.nativeReply(id, false); }
  });
  async function raw(server, request) {
    const res = await window.native('request', {...server, request});
    if (res?.error === 'keys') throw new ClientError('A recipient needs to sign in again to refresh their one-time keys.');
    if (res?.error === 'waiting') throw new ClientError('Waiting for your paired contact to register.');
    if (res?.error === 'denied' && request.token) {
      throw new SessionExpired('Your session ended. Sign in again on this device.');
    }
    if (res?.error === 'denied') throw new ClientError('Account rejected. Check your details and try again.');
    requireValue(res && !res.error, 'Chat service unavailable. Try again.');
    return res;
  }
  async function api(s, op, fields = {}) {
    requireValue(session === s && !s.closing, 'Sign in again.');
    return raw(s.server, {op, token:s.token, ...fields});
  }
  async function spaces(s, action, args = {}) {
    const {result} = await api(s, 'spaces', {command:JSON.stringify({action, ...args})});
    const reasons = {
      invalid_invite:'This invitation has expired or was already used.',
      already_member:'You already belong to this conversation.',
      denied:'You do not have access to this conversation.',
      read_only:'Only the channel owner can publish.',
      conflict:'Membership changed. Check the recipients and try again.',
      limit:'Storage or member limit reached.',
      owner_required:'The owner cannot leave this conversation.'
    };
    requireValue(result && !result.error, Object.hasOwnProperty.call(reasons, result?.error)
      ? reasons[result.error] : 'Could not complete that action.');
    return result;
  }
  async function refill(s) {
    const {available} = await api(s, 'publish', {bundle:'[]'});
    requireValue(integer(available) && available <= 128);
    if (available < 128) {
      const bundle = JSON.stringify(await s.keys.generate(128 - available));
      await api(s, 'publish', {bundle});
    }
    s.keys.consumed = 0;
  }
  const profile = s => ({username:s.username, fingerprint:s.keys.fingerprint(s.username)});
  async function authenticate({username, passphrase, invite}, register) {
    requireValue(!session, 'Sign out first.');
    requireValue(validUser(username), 'Use 4–24 lowercase letters, digits or underscores, starting with a letter.');
    requireValue(typeof passphrase === 'string' && [...passphrase].length >= 15 &&
      [...passphrase].length <= 128, 'Use a passphrase of 15–128 characters.');
    if (register) requireValue(validCode(invite), 'Enter the 43-character account invitation.');
    const saved = await window.native('load', {key:'pair.connection'});
    requireValue(typeof saved === 'string', 'The app needs a configured server.');
    const {host, port, certificate} = JSON.parse(saved);
    requireValue(typeof host === 'string' && host.length && integer(port, 1) && port <= 65535 &&
      typeof certificate === 'string' && certificate.startsWith('-----BEGIN CERTIFICATE-----'));
    const server = {host, port, certificate};
    const features = await raw(server, {op:'features'});
    requireValue(features.e2ee === 2 && features.spaces === 2, 'The server needs the encrypted groups update.');
    let keys, auth;
    try {
      try { keys = await MobileKeys.create(host + ':' + port, username, passphrase, register); }
      catch { throw new ClientError('Check your username and passphrase. Use the original device for this account.'); }
      auth = await raw(server, {op: register ? 'register' : 'login', username,
        password:keys.password, ...(register ? {invite, public:keys.public} : {})});
      keys.password = null;
      requireValue(auth.public === keys.public && typeof auth.token === 'string' && auth.token,
        'This account requires its original device keys.');
      const s = {server, username, keys, token:auth.token, seen:null, photos:new Map(),
        drafts:new Map(), creates:new Map(), previews:new Map(), direct:null};
      session = s;
      await refill(s);
      return profile(s);
    } catch (error) {
      session = null;
      keys?.destroy();
      if (auth?.token) await raw(server, {op:'logout', token:auth.token}).catch(() => {});
      throw error;
    }
  }
  async function pair(s) {
    if (s.direct) return true;
    const me = await api(s, 'me');
    requireValue(me.username === s.username);
    if (!me.other) return false;
    requireValue(validUser(me.other));
    await s.keys.pin(me.other, me.peer_key);
    s.direct = new DirectChat(me, s.keys, (op, fields) => api(s, op, fields));
    return true;
  }
  // Keep snippets in the unlocked session, away from server metadata,
  // preferences and notification payloads.
  function snippet(text, image = false) {
    const line = text.replace(/\s+/gu, ' ').trim();
    const chars = Array.from(line);
    return chars.length > 120 ? chars.slice(0, 119).join('') + '…' :
      line || (image ? 'Photo' : '');
  }
  function cachePost(s, id, row, content) {
    if (!s.closing && (s.previews.get(id)?.last ?? 0) <= row.id) {
      s.previews.set(id, {last:row.id, date:row.date, sender:row.sender,
        preview:snippet(content.text, content.image)});
    }
  }
  async function attachPreviews(s, rooms, ids) {
    for (const id of s.previews.keys()) if (!ids.has(id)) s.previews.delete(id);
    // The spaces list is metadata only. Bound cold-start traffic to one
    // history page per refresh. Never mark the room read or fetch its JPEG.
    let fetched = false;
    for (const room of rooms) {
      if (!room.id || !room.last) continue;
      const old = s.previews.get(room.id);
      if (old && (old.last !== room.last || old.sender !== room.sender)) s.previews.delete(room.id);
      if (!fetched && !s.closing && !s.previews.has(room.id)) {
        fetched = true;
        try {
          const page = await spaces(s, 'history', {id:room.id, before:0});
          const row = page.posts[page.posts.length - 1];
          if (row && row.id === room.last && row.sender === room.sender && integer(row.date)) {
            cachePost(s, room.id, row, await unsealPost(s, room.id, row));
          }
        } catch (error) {
          if (error instanceof SessionExpired || s.keys.closed) throw error;
          // Preview availability must never gate access to the chat list.
        }
      }
      const local = s.previews.get(room.id);
      room.date = local?.date ?? 0;
      room.preview = local?.preview ?? '';
    }
  }
  async function list(s) {
    if (!await pair(s)) return {...profile(s), paired:false, rooms:[], alerts:[]};
    // A single unavailable local direct-message archive must not hide groups.
    // Always process a revoked session, even if the other request also failed.
    const replies = await Promise.allSettled([s.direct.summary(), spaces(s, 'list')]);
    for (const reply of replies) {
      if (reply.status === 'rejected' && reply.reason instanceof SessionExpired) throw reply.reason;
    }
    if (replies[1].status === 'rejected') throw replies[1].reason;
    const data = replies[1].value;
    const directAvailable = replies[0].status === 'fulfilled';
    if (directAvailable) {
      const {text = '', date = 0, ...meta} = replies[0].value;
      s.summary = {...meta, date, preview:snippet(text)};
    }
    const summary = s.summary ?? {last:0, unread:0, sender:''};
    const peer = s.direct.contact;
    const rooms = [{id:0, title:'@' + peer, kind:'direct', count:2, owner:'', muted:false,
      canPost:true, ...summary}];
    const ids = new Set();
    for (const room of data.spaces) {
      const {id, kind, title, owner, muted, count, unread, last, sender} = room;
      requireValue(integer(id, 1) && !ids.has(id) && ['group','channel'].includes(kind) &&
        typeof title === 'string' && title.length && [...title].length <= 80 && validUser(owner) &&
        integer(count, 1) && count <= 256 && integer(unread) && integer(last) &&
        typeof muted === 'boolean' && (!last ? sender === '' : validUser(sender)));
      ids.add(id);
      rooms.push({id, kind, title, owner, muted, count, unread, last, sender,
        canPost:kind === 'group' || owner === s.username});
    }
    await attachPreviews(s, rooms, ids);
    rooms.sort((a, b) => (b.date || 0) - (a.date || 0));
    const alerts = [];
    for (const r of rooms) {
      if (s.seen && r.last > (s.seen.get(r.id) ?? 0) && r.unread && !r.muted &&
          r.sender !== s.username) alerts.push({id:r.id, title:r.title});
    }
    s.seen = new Map(rooms.map(r => [r.id, r.last]));
    if (s.keys.consumed >= 16) await refill(s);
    return {...profile(s), paired:true, rooms, alerts,
      ...(directAvailable ? {} : {warning:'Direct messages could not refresh. Retrying…'})};
  }
  async function members(s, id, sending = false) {
    let names;
    if (!id) names = [s.username, s.direct.contact];
    else {
      const room = await spaces(s, 'members', {id});
      names = room.members;
      requireValue(Array.isArray(names) && names.length <= 256 && names.every(validUser) &&
        names.includes(s.username) && new Set(names).size === names.length);
      if (sending && room.kind === 'channel') requireValue(names[0] === s.username,
        'Only the channel owner can publish.');
      for (const name of names) await s.keys.pin(name, room.keys[name]);
    }
    const members = names.sort().map(username => ({username, fingerprint:s.keys.fingerprint(username)}));
    return {members, approval:hash(JSON.stringify([s.username, id, members]))};
  }
  const context = (id, nonce, part) => {
    requireValue(typeof nonce === 'string' && /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(nonce));
    return 'room:' + id + ':' + nonce + ':' + part;
  };
  function bounded(map, key, item, limit) {
    map.delete(key);
    map.set(key, item);
    if (map.size > limit) map.delete(map.keys().next().value);
  }
  async function unsealPost(s, id, row) {
    const {sender, nonce} = row;
    try {
      await s.keys.pin(sender, row.public);
      const data = await s.keys.open(context(id, nonce, 'text'), row.text, sender);
      try {
        requireValue(data.length > 0 && data[0] === Number(row.image));
        const text = dec.decode(data.subarray(1));
        if (row.image) bounded(s.photos, id + '/' + row.id, {sender, nonce, public:row.public}, 2048);
        return {text, image:row.image};
      } finally { sodium.memzero(data); }
    } catch (error) {
      if (error instanceof ClientError || s.keys.closed) throw error;
      // Older messages may predate the recipient's membership.
      return {text:'Message unavailable or unverified', image:false};
    }
  }
  async function history(s, {id, before = 0, saved = false, query = ''}) {
    requireValue(integer(before) && typeof saved === 'boolean' && typeof query === 'string');
    requireValue(id || !saved, 'Bookmarks are available in groups and channels.');
    const q = query.trim().toLocaleLowerCase();
    let posts = [], more = false;
    do {
      const page = id ? await spaces(s, saved ? 'search' : 'history',
        {id, before, ...(saved ? {saved} : {})}) : await s.direct.history(before);
      let previous = 0;
      const rows = [];
      for (const row of page.posts) {
        requireValue(!s.closing, 'Session closing.');
        requireValue(integer(row.id, 1) && row.id > previous && (!before || row.id < before) &&
          integer(row.date) && validUser(row.sender));
        previous = row.id;
        const content = id ? await unsealPost(s, id, row) : {text:row.text, image:false};
        if (id && !before && !saved && row === page.posts[page.posts.length - 1]) {
          cachePost(s, id, row, content);
        }
        if (!q || content.text.toLocaleLowerCase().includes(q)) {
          rows.push({id:row.id, date:row.date, sender:row.sender, saved:!!row.saved, ...content});
        }
      }
      posts = rows.concat(posts);
      more = !!page.more && page.posts.length > 0;
      before = page.posts[0]?.id;
    } while (q && more && posts.length < 30);
    if (s.keys.consumed >= 16) await refill(s);
    // PostgreSQL space pages contain 32 rows. Native consumers page in
    // batches of 30 for both protocols, using the oldest returned id.
    if (posts.length > 30) return {posts:posts.slice(-30), more:true};
    return {posts, more};
  }
  function jpeg(bytes) {
    requireValue(bytes.length >= 4 && bytes.length <= 524288 && bytes[0] === 255 &&
      bytes[1] === 216 && bytes[2] === 255, 'Choose a JPEG photo up to 512 KiB.');
  }
  async function photo(s, {id, post}) {
    requireValue(integer(post, 1));
    const row = s.photos.get(id + '/' + post);
    requireValue(row, 'Reopen this message before viewing its photo.');
    const data = await spaces(s, 'image', {id, post});
    requireValue(row.sender === data.sender && row.nonce === data.nonce && row.public === data.public);
    const bytes = await s.keys.open(context(id, row.nonce, 'photo'), data.image, data.sender);
    try {
      jpeg(bytes);
      return {image:sodium.to_base64(bytes, sodium.base64_variants.ORIGINAL)};
    } finally { sodium.memzero(bytes); }
  }
  async function send(s, {id, text = '', image = '', approval = ''}) {
    requireValue(typeof text === 'string' && typeof image === 'string' &&
      (text.trim() || image) && [...text].length <= 4096 && dec.decode(enc.encode(text)) === text,
      'Enter a message of up to 4096 characters or attach a photo.');
    requireValue(id || !image, 'Direct messages support text only.');
    requireValue(image.length <= 699052, 'Choose a smaller photo.');
    const roster = await members(s, id, true);
    if (approval !== roster.approval) return {confirm:true, ...roster};
    if (!id) return {id:await s.direct.send(text)};
    const digest = hash(JSON.stringify([id, text, image, approval]));
    let post = s.drafts.get(digest);
    if (!post) {
      const nonce = uuid();
      const bytes = image ? sodium.from_base64(image, sodium.base64_variants.ORIGINAL) : null;
      const plain = enc.encode((bytes ? '\x01' : '\x00') + text);
      try {
        if (bytes) jpeg(bytes);
        const {bundles} = await api(s, 'claim', {space:String(id), amount:bytes ? '2' : '1'});
        const names = roster.members.map(m => m.username);
        const body = await s.keys.seal(context(id, nonce, 'text'), plain, names, bundles, 0);
        const pic = bytes ? await s.keys.seal(context(id, nonce, 'photo'), bytes, names, bundles, 1) : '';
        post = {id, nonce, text:body, image:pic};
        // An ambiguous transport failure must retry the same encrypted packet.
        bounded(s.drafts, digest, post, 8);
      } finally {
        sodium.memzero(plain);
        if (bytes) sodium.memzero(bytes);
      }
    }
    const result = await spaces(s, 'post', post);
    requireValue(integer(result.id, 1));
    s.drafts.delete(digest);
    return {id:result.id};
  }
  async function command(op, args) {
    requireValue(args && Object.getPrototypeOf(args) === Object.prototype);
    if (op === 'register' || op === 'login') return authenticate(args, op === 'register');
    const s = session;
    if (op === 'logout') {
      const token = s?.token;
      lock();
      if (s) {
        try { await raw(s.server, {op:'logout', token}); }
        catch (error) {
          if (!(error instanceof SessionExpired)) {
            return {warning:'Signed out locally. The service could not confirm sign-out.'};
          }
        }
      }
      return {};
    }
    requireValue(s && !s.keys.closed && !s.closing, 'Sign in again on your original device.');
    if (op === 'list') return list(s);
    requireValue(await pair(s), 'Waiting for your paired contact to register.');
    if (op === 'create') {
      const {title, kind} = args;
      requireValue(typeof title === 'string' && title.trim() && [...title.trim()].length <= 80 &&
        ['group','channel'].includes(kind), 'Choose a group or channel name of up to 80 characters.');
      const key = JSON.stringify([kind, title.trim()]);
      const nonce = s.creates.get(key) || uuid();
      bounded(s.creates, key, nonce, 8);
      const result = await spaces(s, 'create', {kind, title:title.trim(), nonce});
      requireValue(integer(result.id, 1));
      s.creates.delete(key);
      return {id:result.id};
    }
    if (op === 'join') {
      requireValue(validCode(args.code), 'Enter a 43-character group or channel invitation.');
      const {id} = await spaces(s, 'join', {code:args.code});
      requireValue(integer(id, 1));
      return {id};
    }
    const {id} = args;
    requireValue(integer(id), 'Select a conversation.');
    switch (op) {
      case 'history': return history(s, args);
      case 'members': return members(s, id);
      case 'send': return send(s, args);
      case 'read':
        requireValue(integer(args.through, 1));
        if (id) await spaces(s, 'read', {id, through:args.through});
        else await s.direct.read(args.through);
        return {};
    }
    requireValue(id > 0, 'Select a group or channel.');
    switch (op) {
      case 'photo': return photo(s, args);
      case 'invite': {
        const {code} = await spaces(s, 'invite', {id});
        requireValue(validCode(code));
        return {code};
      }
      case 'remove':
        requireValue(validUser(args.username));
        await spaces(s, 'remove', {id, username:args.username});
        break;
      case 'leave':
        await spaces(s, 'leave', {id});
        s.previews.delete(id);
        for (const key of s.photos.keys()) if (key.startsWith(id + '/')) s.photos.delete(key);
        break;
      case 'mute':
        requireValue(typeof args.muted === 'boolean');
        await spaces(s, 'mute', {id, muted:args.muted});
        break;
      case 'bookmark':
        requireValue(integer(args.post, 1) && typeof args.saved === 'boolean');
        await spaces(s, 'bookmark', {id, post:args.post, saved:args.saved});
        break;
      default: throw new ClientError('Unsupported action.');
    }
    return {};
  }

  // One active command per identity. The native storage callbacks above run
  // independently so cryptographic state is durable before another command runs.
  window.pairCall = (id, op, args = {}) => {
    if (typeof id !== 'string' || !id.length || id.length > 128) return;
    if (op === 'logout' && session) session.closing = true;
    const execute = async () => {
      try {
        const value = await command(op, args);
        emit({action:'result', id, ok:true, value});
      } catch (error) {
        if (error instanceof SessionExpired || session?.keys.closed) {
          lock();
          emit({action:'result', id, ok:false, sessionExpired:true,
            error:'Session ended. Sign in again on this device.'});
          return;
        }
        const reason = error instanceof ClientError ? error.message :
          'Independent Chat could not verify this operation. Check your account and local keys.';
        emit({action:'result', id, ok:false, error:reason});
      }
    };
    queue = queue.then(execute, execute);
  };
  window.sodium.ready.then(() => emit({action:'ready', id:'ready'}));
})();
