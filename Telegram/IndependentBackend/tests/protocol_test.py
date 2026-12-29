"""End-to-end regression for the shared headless mobile protocol and Desktop."""
import argparse
import asyncio
from base64 import b64decode
import os
from pathlib import Path
import secrets
import sys
from tempfile import TemporaryDirectory
from uuid import uuid4

from playwright.async_api import async_playwright, expect
from mobile_fixture import Mobile, backend


def stage(label):
    print('Checking', label, flush=True)


def room(status, identifier):
    entries = [r for r in status['rooms'] if r['id'] == identifier]
    assert len(entries) == 1
    return entries[0]


def alert_ids(status):
    assert all(set(a) == {'id', 'title'} for a in status['alerts'])
    return [a['id'] for a in status['alerts']]


def pins(result):
    entries = result['members']
    assert len({p['username'] for p in entries}) == len(entries)
    return {p['username']: p['fingerprint'] for p in entries}


def posts(page):
    rows = page['posts']
    assert [r['id'] for r in rows] == sorted({r['id'] for r in rows})
    assert all(isinstance(r['date'], int) and r['date'] > 0 for r in rows)
    return [r['text'] for r in rows]


class Desktop:
    name = 'maple'

    def __init__(self, port, cert, actor):
        from signin import Connection
        self.conn = Connection(cert, port)
        self.actor = actor
        self.password = secrets.token_urlsafe(24)
        self.nonce = -(1 << 63)

    async def register(self, invite):
        await self.conn.request('register', invite=invite, username=self.name, password=self.password)

    async def connect(self, peer):
        from secure_spaces import SecureSpaces
        actual = await self.conn.request('me')
        assert actual['other'] == peer and actual['actor'] == self.actor
        self.pins = self.conn.keys.fingerprints([peer, self.name])
        self.spaces = SecureSpaces(self.conn)

    async def send(self, text, retry=False):
        import wire as w
        self.nonce += 1
        packet = (w.tag(w.SEND) + w.ints(128) + w.input_peer(self.actor, 303 - self.actor)
                  + w.string(text) + w.long(self.nonce))
        body = await self.conn.outgoing(packet.hex(), self.actor)
        assert w.string(text) not in bytes.fromhex(body)
        reply = await self.conn.request('rpc', body=body)
        assert reply['reply'].startswith('OK ' + w.tag(w.SENT).hex())
        if retry:
            assert await self.conn.request('rpc', body=body) == reply

    async def history(self, expected):
        import secure_direct
        import wire as w
        packet = (w.tag(w.GET_HISTORY) + w.input_peer(self.actor, 303 - self.actor)
                  + w.ints(0, 0, 0, 100, 0, 0) + w.long(0))
        response = (await self.conn.request('rpc', body=packet.hex()))['reply']
        assert response.startswith('OK ')
        body = bytes.fromhex(secure_direct.incoming(response, self.actor, self.conn.keys)[3:])
        for text in expected:
            assert body.count(w.string(text)) == 1
        await self.conn.refill()

    async def space(self, action, **args):
        return await self.spaces.handle(dict(action=action, **args))

    async def post(self, space, text, image=''):
        reply = await self.space('post', id=space, text=text, image=image,
                                 nonce=str(uuid4()), approved=sorted(self.pins))
        return reply['id']


async def prepare(browser, mode, host, port, cert, codes, args, desktop, legacy):
    m = Mobile(browser, mode, 'birch', host, port, cert)
    if legacy:
        stage(mode + ' upgrade from a 0.4.2 UI profile and message archive')
        await desktop.register(codes[0])
        await m.legacy_register(args.previous, codes[1])
        await desktop.connect(m.name)
        await m.page.locator('#paired').click()
        await m.page.locator('#text').fill('From my previous profile')
        await m.page.locator('#send').click()
        await m.page.locator('#proceed').click()
        await expect(m.page.locator('#messages article p')).to_have_text(['From my previous profile'])
        await desktop.history(['From my previous profile'])
        await m.close()
        await desktop.send('Waiting across the upgrade 🌿', retry=True)
        await m.launch(args.web)
        await m.rejects('login', username=m.name, passphrase=secrets.token_urlsafe(24))
        assert await m.sign_in() == desktop.pins[m.name]
        first = await m.call('list')
        assert first['paired'] and room(first, 0)['unread'] == 1
        history = await m.history(0)
        assert posts(history) == ['From my previous profile', 'Waiting across the upgrade 🌿']
        assert room(await m.call('list'), 0)['unread'] == 1
        await m.call('read', id=0, through=history['posts'][-1]['id'])
    else:
        stage(mode + ' new registration, waiting state and pairing')
        await m.launch(args.web)
        fingerprint = await m.sign_in(codes[0])
        first = await m.call('list')
        assert not first['paired'] and not first['rooms']
        await desktop.register(codes[1])
        await desktop.connect(m.name)
        assert fingerprint == desktop.pins[m.name]
    listing = await m.call('list')
    assert listing['paired'] and listing['username'] == m.name
    assert listing['fingerprint'] == desktop.pins[m.name]
    assert room(listing, 0)['kind'] == 'direct' and room(listing, 0)['canPost']
    assert room(listing, 0)['unread'] == 0
    return m


async def direct(m, desktop):
    stage('direct messages, approval, explicit read and one local alert')
    remote = 'Trail from Desktop 🌅'
    local = 'Trail from mobile. ' + '🌊' * 70
    await desktop.send(remote, retry=True)
    updated = await m.call('list')
    assert alert_ids(updated) == [0] and room(updated, 0)['unread'] == 1
    preview = room(updated, 0)
    assert preview['preview'] == remote and preview['date'] > 0
    assert alert_ids(await m.call('list')) == []
    page = await m.history(0)
    assert posts(page)[-1] == remote
    assert preview['date'] == page['posts'][-1]['date']
    assert room(await m.call('list'), 0)['unread'] == 1
    mid = page['posts'][-1]['id']
    await m.call('read', id=0, through=mid)
    assert room(await m.call('list'), 0)['unread'] == 0
    before = m.requests['claim']
    pending = await m.call('send', id=0, text=local, image='', approval='')
    assert pending['confirm'] and pins(pending) == desktop.pins
    assert m.requests['claim'] == before
    assert pins(await m.call('members', id=0)) == desktop.pins
    sent = await m.call('send', id=0, text=local, image='', approval=pending['approval'])
    assert sent['id'] == mid + 1
    await desktop.history([remote, local])
    assert posts(await m.history(0, query='TRAIL')) == [remote, local]
    await m.rejects('bookmark', id=0, post=mid, saved=True)
    await m.rejects('send', id=0, text=local, image=await m.image('#88ab45'),
                    approval=pending['approval'])
    assert alert_ids(await m.call('list')) == []
    return [remote, local]


async def groups(m, desktop):
    stage('new group, one-use invitation and stale approval after member joins')
    group = (await m.call('create', title='Trail markers', kind='group'))['id']
    solo = await m.call('members', id=group)
    code = (await m.call('invite', id=group))['code']
    assert (await desktop.space('join', code=code))['id'] == group
    assert 'error' in await desktop.space('join', code=code)
    photo = await m.image('#148862')
    caption = 'Lakeshore photo 🌱'
    draft = dict(id=group, text=caption, image=photo)
    pending = await m.call('send', **draft, approval=solo['approval'])
    assert pending['confirm'] and pins(pending) == desktop.pins
    assert not posts(await m.history(group))
    stage('mobile JPEG and caption decrypt on Desktop')
    approval = pending['approval']
    sent = await m.call('send', **draft, approval=approval)
    first = sent['id']
    page = await desktop.space('history', id=group, before=0)
    assert page['posts'][0]['text'] == caption
    assert (await desktop.space('image', id=group, post=first))['image'] == photo
    assert alert_ids(await m.call('list')) == []
    stage('Desktop JPEG, bookmark, saved-only search, read and mute')
    other = await m.image('#2b5874')
    title = 'Lakeshore at dusk'
    back = await desktop.post(group, title, other)
    listing = await m.call('list')
    assert room(listing, group)['unread'] == 1 and alert_ids(listing) == [group]
    preview = room(listing, group)
    assert preview['preview'] == title and preview['date'] > 0
    page = await m.history(group)
    assert posts(page) == [caption, title]
    assert preview['date'] == page['posts'][-1]['date']
    assert room(await m.call('list'), group)['unread'] == 1
    assert page['posts'][1]['sender'] == desktop.name and page['posts'][1]['image']
    assert (await m.call('photo', id=group, post=back))['image'] == other
    await m.call('bookmark', id=group, post=back, saved=True)
    assert posts(await m.history(group, saved=True, query='DUSK')) == [title]
    assert not posts(await m.history(group, saved=True, query='PHOTO'))
    await m.call('read', id=group, through=back)
    await m.call('mute', id=group, muted=True)
    assert room(await m.call('list'), group)['muted']
    await desktop.post(group, 'Quiet update')
    quiet = await m.call('list')
    assert alert_ids(quiet) == [] and room(quiet, group)['unread'] == 1
    await m.call('mute', id=group, muted=False)
    assert not room(await m.call('list'), group)['muted']
    await desktop.post(group, 'After unmuting')
    assert alert_ids(await m.call('list')) == [group]
    assert alert_ids(await m.call('list')) == []
    return group, back, other, title


async def channels(m, desktop):
    stage('Desktop-owned channel, joining, subscriber limits and leaving')
    channel = (await desktop.space('create', kind='channel', title='Forecast',
                                   nonce=str(uuid4())))['id']
    code = (await desktop.space('invite', id=channel))['code']
    assert (await m.call('join', code=code))['id'] == channel
    await m.rejects('join', code=code)
    assert not room(await m.call('list'), channel)['canPost']
    recipients = await m.call('members', id=channel)
    await m.rejects('send', id=channel, text='Not permitted', image='',
                    approval=recipients['approval'])
    await m.rejects('invite', id=channel)
    await m.rejects('remove', id=channel, username=desktop.name)
    await desktop.post(channel, 'Cloudy tomorrow')
    assert alert_ids(await m.call('list')) == [channel]
    assert posts(await m.history(channel)) == ['Cloudy tomorrow']
    await m.call('leave', id=channel)
    await m.rejects('history', id=channel, expired=False)
    await m.rejects('join', code=code)
    assert channel not in {r['id'] for r in (await m.call('list'))['rooms']}
    stage('mobile-owned channel, confirmation and encrypted publishing')
    second = (await m.call('create', kind='channel', title='River conditions'))['id']
    invite = (await m.call('invite', id=second))['code']
    assert (await desktop.space('join', code=invite))['id'] == second
    assert room(await m.call('list'), second)['canPost']
    approval = (await m.call('members', id=second))['approval']
    assert (await m.call('send', id=second, text='Low tide', image='', approval=approval))['id']
    result = await desktop.space('history', id=second, before=0)
    assert result['posts'][0]['text'] == 'Low tide'
    await m.rejects('leave', id=second)


async def reopen(m, desktop, web, direct_text, group_data):
    stage('logout, denied access without a session and restored encrypted history')
    group, post, image, title = group_data
    await m.call('logout')
    await m.rejects('list')
    await m.rejects('history', id=group)
    await m.launch(web)
    await m.rejects('login', username=m.name, passphrase=secrets.token_urlsafe(24))
    assert await m.sign_in() == desktop.pins[m.name]
    assert alert_ids(await m.call('list')) == []
    assert posts(await m.history(0))[-2:] == direct_text
    await m.rejects('photo', id=group, post=post)
    assert posts(await m.history(group, saved=True)) == [title]
    assert (await m.call('photo', id=group, post=post))['image'] == image
    await m.call('bookmark', id=group, post=post, saved=False)
    assert not posts(await m.history(group, saved=True))
    stage('bad input, owner removal and denied access after removal')
    approval = (await m.call('members', id=group))['approval']
    await m.rejects('send', id=group, text='Only JPEG', image='QUJDRA==', approval=approval)
    await m.rejects('send', id=group, text='x' * 4097, image='', approval=approval)
    await m.rejects('read', id=group, through=0)
    await m.rejects('send', id=group, text=' ', image='', approval=approval)
    await m.call('remove', id=group, username=desktop.name)
    assert (await desktop.space('history', id=group, before=0))['error'] == 'denied'
    assert (await m.call('send', id=group, text='Roster changed', image='',
                         approval=approval))['confirm']


def check_storage(state, m, direct_text, group_data):
    from database import transaction
    import wire as w
    stage('DCE2 storage, fresh one-time keys and passphrase separation')
    with transaction(state) as db:
        direct_rows = db.execute('SELECT body FROM messages').fetchall()
        group_rows = db.execute('SELECT body,image FROM space_posts').fetchall()
        consumed = db.execute('SELECT COUNT(*) FROM prekeys WHERE consumed').fetchone()[0]
    assert direct_rows and group_rows
    packets = [b64decode(w.envelope(body), validate=True) for body, in direct_rows]
    images = [bytes(image) for _, image in group_rows if image]
    assert len(images) == 2
    packets.extend(images)
    packets.extend(b64decode(body, validate=True) for body, _ in group_rows)
    assert all(packet[64:68] == b'DCE2' for packet in packets)
    assert all(packet[68:70] == b'\x00\x01' for packet in packets)
    assert len({packet[70:102] for packet in packets}) == consumed == len(packets)
    private = direct_text + [group_data[3], 'Lakeshore photo', m.password]
    for text in private:
        assert all(text.encode() not in packet for packet in packets)
        assert all(text not in value for value in m.store.values())
    assert all(b64decode(group_data[2]) not in packet for packet in images)


async def recovery(m, desktop, hub, group):
    from auth_input import login_secret
    from database import transaction

    def counters():
        with transaction(hub.root) as db:
            return db.execute('SELECT seen, unread FROM accounts WHERE uid=%s',
                              (303 - desktop.actor,)).fetchone()

    stage('temporary direct archive read failure preserves groups and unread state')
    text = 'Keep the unread marker through recovery'
    await desktop.send(text)
    # Visit history first so the received text is in the local archive.
    page = await m.history(0)
    assert posts(page)[-1] == text
    through = page['posts'][-1]['id']
    unread = counters()
    assert unread[1] == 1 and unread[0] < through
    m.block_archive = True
    try:
        listing = await m.call('list')
        await m.rejects('history', id=group, expired=False)
    finally:
        m.block_archive = False
    assert m.archive_failures >= 1
    assert isinstance(listing.get('warning'), str) and listing['warning'].strip()
    assert text not in listing['warning'] and m.password not in listing['warning']
    assert room(listing, group)['kind'] == 'group'
    assert counters() == unread
    restored = await m.call('list')
    assert not restored.get('warning') and room(restored, 0)['unread'] == 1
    assert counters() == unread

    stage('hub revocation expires the active profile and permits immediate sign-in')
    # A separate authenticated login for this synthetic account revokes all
    # its sessions. No session or raw account material is taken from the UI.
    token = await asyncio.to_thread(hub.accounts.login, m.name, login_secret(m.name, m.password))
    hub.accounts.revoke_all(token)
    await m.rejects('list', expired=True)
    assert await m.sign_in() == desktop.pins[m.name]
    assert room(await m.call('list'), 0)['unread'] == 1
    assert posts(await m.history(0))[-1] == text and counters() == unread
    stage('outgoing direct message with an older incoming message still unread')
    approval = (await m.call('members', id=0))['approval']
    await m.call('send', id=0, text='My own reply', image='', approval=approval)
    status = await m.call('list')
    assert not alert_ids(status) and room(status, 0)['sender'] == m.name
    assert counters() == unread
    await m.call('read', id=0, through=through)
    assert counters() == (through, 0)
    stage('offline logout reports a warning and still locks the local session')
    m.offline_logout = True
    try:
        result = await m.call('logout')
    finally:
        m.offline_logout = False
    assert isinstance(result.get('warning'), str) and result['warning'].strip()
    await m.rejects('list')
    assert await m.sign_in() == desktop.pins[m.name]


async def pagination(m, desktop):
    stage('30-message pages, exclusive cursors, search across pages and key refill')
    group = (await m.call('create', title='Pagination', kind='group'))['id']
    invite = (await m.call('invite', id=group))['code']
    await desktop.space('join', code=invite)
    texts = ['river item %02d' % index for index in range(33)]
    for text in texts:
        await desktop.post(group, text)
    before = m.requests['publish']
    page = await m.history(group)
    assert m.requests['publish'] >= before + 2
    assert posts(page) == texts[-30:] and page['more']
    older = await m.history(group, before=page['posts'][0]['id'])
    assert posts(older) == texts[:3] and not older['more']
    assert posts(await m.history(group, query='ITEM 00')) == [texts[0]]
    assert posts(await m.history(group, query='river')) == texts[-30:]
    for text in texts:
        await desktop.send(text)
    before = m.requests['publish']
    latest = await m.history(0)
    assert m.requests['publish'] >= before + 2
    assert posts(latest) == texts[-30:] and latest['more']
    older = await m.history(0, before=latest['posts'][0]['id'])
    assert posts(older)[-3:] == texts[:3]
    assert posts(await m.history(0, query='item 00')) == [texts[0]]


async def exercise(browser, mode, args, legacy):
    async with backend() as (hub, host, port, cert):
        desktop = Desktop(port, cert, 101 if legacy else 202)
        mobile = None
        try:
            mobile = await prepare(browser, mode, host, port, cert, hub.accounts.new_pair(),
                                   args, desktop, legacy)
            direct_text = await direct(mobile, desktop)
            group_data = await groups(mobile, desktop)
            await channels(mobile, desktop)
            await reopen(mobile, desktop, args.web, direct_text, group_data)
            await recovery(mobile, desktop, hub, group_data[0])
            check_storage(cert.parent, mobile, direct_text, group_data)
            if mode == 'ios' and not legacy:
                await pagination(mobile, desktop)
            stage('parallel command callbacks return to their own caller')
            state, roster = await asyncio.gather(
                mobile.call('list'), mobile.call('members', id=0))
            assert state['username'] == mobile.name and pins(roster) == desktop.pins
            await mobile.call('logout')
            assert not mobile.errors and not mobile.pending
            print('PASS', mode, 'upgrade' if legacy else 'fresh',
                  'commands', mobile.count, 'TLS requests',
                  sum(mobile.requests.values()), flush=True)
        finally:
            if mobile:
                await mobile.close()
            await desktop.conn.finish()


async def main(args):
    async with async_playwright() as engine:
        browser = await engine.chromium.launch(headless=True)
        try:
            for legacy in ([False, True] if args.previous else [False]):
                for mode in ('android', 'ios'):
                    with TemporaryDirectory() as folder:
                        os.environ['XDG_DATA_HOME'] = folder
                        await exercise(browser, mode, args, legacy)
        finally:
            await browser.close()


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--backend', type=Path, required=True)
    parser.add_argument('--previous', type=Path, help='Optional 0.4.2 web assets for the upgrade case')
    parser.add_argument('--web', type=Path, default=Path(__file__).resolve().parents[1] / 'web')
    args = parser.parse_args()
    if not __debug__:
        raise SystemExit('Enable Python assertions.')
    socket = os.environ.get('PGHOST', '')
    if (not os.environ.get('PGDATABASE') or not Path(socket).is_absolute()
            or ',' in socket or not Path(socket).is_dir()
            or os.environ.get('PGHOSTADDR') or os.environ.get('PGSERVICE')):
        raise SystemExit('Set PGDATABASE and PGHOST for a disposable database on a local Unix socket.')
    sys.path.insert(0, str(args.backend.resolve(strict=True)))
    os.umask(0o077)
    try:
        asyncio.run(main(args))
    except Exception as error:
        # Suppress Playwright's raw form and assertion values in unattended logs.
        lines = []
        trace = error.__traceback__
        while trace:
            file = Path(trace.tb_frame.f_code.co_filename).name
            if file in ('protocol_test.py', 'mobile_fixture.py'):
                lines.append(f'{file}:{trace.tb_lineno}')
            trace = trace.tb_next
        raise SystemExit(f'FAIL {type(error).__name__} at {" ".join(lines)}') from None
