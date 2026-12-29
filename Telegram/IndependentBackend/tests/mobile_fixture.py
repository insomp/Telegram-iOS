"""Private TLS and Playwright bridge fixtures. No system profile or external endpoints."""
import asyncio
from collections import Counter
from contextlib import asynccontextmanager
from ipaddress import ip_address
import json
import mimetypes
from pathlib import Path
import re
import secrets
import ssl
from tempfile import TemporaryDirectory
from urllib.parse import urlsplit

from playwright.async_api import expect

ASSETS = {'index.html', 'sodium.js', 'keys.js', 'direct.js', 'engine.js'}
LIMIT = 3 * 1024 * 1024
ADAPTER = r"""
(() => {
  const send = event => {
    if (typeof event !== EXPECTED_TYPE || event === null) throw new Error('Unexpected native event type');
    const msg = typeof event === 'string' ? JSON.parse(event) : event;
    window.fixtureDispatch(msg).then(r => {
      if (r != null) window.nativeReply(msg.id, r.ok, r.value);
    });
  };
  BRIDGE
})();
"""


class Rejected(Exception):
    """The JS engine declined a command. Never print its payload."""

    def __init__(self, expired):
        super().__init__()
        self.expired = expired


@asynccontextmanager
async def backend():
    from database import drop_schema, schema_name
    from hub import Hub, initialize

    with TemporaryDirectory() as folder:
        state = Path(folder) / 'state'
        initialize(state)
        schema = schema_name(state)
        try:
            hub = Hub(state)
            async with await hub.start(0) as listener:
                try:
                    host, port = listener.sockets[0].getsockname()[:2]
                    assert ip_address(host).is_loopback
                    yield hub, host, port, state / 'server.pem'
                finally:
                    hub.disconnect()
        finally:
            drop_schema(schema)


class Mobile:
    def __init__(self, browser, mode, name, host, port, cert):
        self.browser, self.mode, self.name = browser, mode, name
        self.password = secrets.token_urlsafe(24)
        self.port = port
        self.origin = f'https://{host}:{port}'
        self.pem = cert.read_text('ascii').strip()
        self.der = ssl.PEM_cert_to_DER_cert(self.pem)
        self.tls = ssl.create_default_context(cafile=str(cert))
        self.tls.minimum_version = ssl.TLSVersion.TLSv1_3
        self.settings = dict(host=host, port=port, certificate=self.pem)
        self.store = {'pair.connection': json.dumps(self.settings)}
        self.pending = {}
        self.errors = []
        self.requests = Counter()
        self.block_archive = False
        self.archive_failures = 0
        self.offline_logout = False
        self.count = 0
        self.context = None

    async def _request(self, data):
        if (data.get('host') != self.settings['host'] or int(data['port']) != self.port or
                data['certificate'].strip() != self.pem):
            raise ValueError('Untrusted destination')
        frame = data['request']
        if isinstance(frame, str):
            frame = json.loads(frame)
        self.requests[frame['op']] += 1
        body = json.dumps(frame, ensure_ascii=False, separators=(',', ':')).encode() + b'\n'
        if len(body) > LIMIT or self.password.encode() in body:
            raise ValueError('Invalid request')
        reader, writer = await asyncio.open_connection(
            self.settings['host'], self.port, ssl=self.tls, server_hostname='localhost',
            ssl_handshake_timeout=6, limit=LIMIT)
        try:
            tls = writer.get_extra_info('ssl_object')
            if tls.version() != 'TLSv1.3' or tls.getpeercert(binary_form=True) != self.der:
                raise ValueError('Untrusted connection')
            writer.write(body)
            await writer.drain()
            reply = await reader.readline()
            if not reply.endswith(b'\n') or len(reply) > LIMIT:
                raise ValueError('Invalid reply')
            return json.loads(reply)
        finally:
            writer.close()
            await writer.wait_closed()

    async def _dispatch(self, msg):
        try:
            action = msg['action']
            if action == 'ready':
                assert msg['id'] == 'ready' and not self.ready.is_set()
                self.ready.set()
                return None
            if action == 'result':
                future = self.pending[msg['id']]
                if msg['ok'] is True:
                    future.set_result(msg['value'])
                else:
                    assert msg['ok'] is False and isinstance(msg['error'], str) and msg['error']
                    assert self.password not in msg['error']
                    expired = msg.get('sessionExpired', False)
                    assert type(expired) is bool
                    future.set_exception(Rejected(expired))
                return None
            if action == 'request':
                if self.offline_logout and msg['request']['op'] == 'logout':
                    return dict(ok=False, value='offline')
                value = await asyncio.wait_for(self._request(msg), 22)
            elif action == 'load':
                # Simulate an unavailable device archive without changing the
                # identity, account settings or any saved ciphertext.
                if self.block_archive and re.fullmatch(r'[0-9a-f]{64}-[0-9a-f]{64}', msg['key']):
                    self.archive_failures += 1
                    return dict(ok=False, value='storage')
                value = self.store.get(msg['key'])
            elif action == 'save':
                assert isinstance(msg['key'], str) and isinstance(msg['value'], str)
                assert self.password not in msg['value']
                self.store[msg['key']] = msg['value']
                value = True
            else:
                raise ValueError('Unknown bridge operation')
            return dict(ok=True, value=value)
        except Exception as error:
            self.errors.append(type(error).__name__)
            return dict(ok=False, value='Operation unavailable')

    async def _route(self, route):
        url = urlsplit(route.request.url)
        path = (self.assets / url.path.lstrip('/')).resolve()
        if (url.scheme != 'https' or url.netloc != urlsplit(self.origin).netloc or
                not path.is_relative_to(self.assets)):
            self.errors.append('external request')
            return await route.abort()
        if url.path != '/' + path.name or path.name not in self.allowed or not path.is_file():
            return await route.fulfill(status=404, body='')
        mime = mimetypes.guess_type(str(path))[0] or 'application/octet-stream'
        return await route.fulfill(path=str(path), content_type=mime,
                                   headers={'Cache-Control': 'no-store'})

    async def launch(self, assets, *, legacy=False):
        if self.context:
            await self.close()
        self.assets = assets.resolve(strict=True)
        self.allowed = ASSETS | {'app.js', 'styles.css'} if legacy else ASSETS
        self.ready = asyncio.Event()
        self.context = await self.browser.new_context(
            is_mobile=True, has_touch=True, service_workers='block',
            viewport={'width': 390, 'height': 844})
        await self.context.expose_function('fixtureDispatch', self._dispatch)
        await self.context.route('**/*', self._route)
        if self.mode == 'android':
            bridge = 'window.Android = {postMessage: send};'
        else:
            bridge = 'window.webkit = {messageHandlers: {native: {postMessage: send}}};'
        kind = "'string'" if self.mode == 'android' else "'object'"
        await self.context.add_init_script(
            script=ADAPTER.replace('BRIDGE', bridge).replace('EXPECTED_TYPE', kind))
        self.page = await self.context.new_page()
        self.page.on('pageerror', lambda e: self.errors.append('JS error'))
        await self.page.goto(self.origin + '/index.html')
        if not legacy:
            await asyncio.wait_for(self.ready.wait(), 15)
        assert not self.errors

    async def legacy_register(self, assets, invite):
        # The previous UI must create its own vault and persist its own endpoint.
        self.store.clear()
        await self.launch(assets, legacy=True)
        p = self.page
        await p.locator('#register').click()
        await p.locator('#invite').fill(invite)
        await p.locator('#username').fill(self.name)
        await p.locator('#password').fill(self.password)
        await p.locator('#connection summary').click()
        await p.locator('#host').fill(self.settings['host'])
        await p.locator('#port').fill(str(self.port))
        await p.locator('#certificate').fill(self.pem)
        await p.locator('#submit').click()
        await expect(p.locator('#paired')).to_be_visible(timeout=32000)
        assert json.loads(self.store['pair.connection']) == self.settings
        assert any(k.startswith('identity-') for k in self.store)

    async def call(self, action, **fields):
        self.count += 1
        identifier = 'ui' + str(self.count)
        answer = self.pending[identifier] = asyncio.get_running_loop().create_future()
        try:
            await self.page.evaluate('([id,op,args]) => { window.pairCall(id, op, args); }',
                                     [identifier, action, fields])
            result = await asyncio.wait_for(answer, 32)
            assert isinstance(result, dict) and not self.errors
            return result
        finally:
            self.pending.pop(identifier)

    async def rejects(self, action, *, expired=None, **fields):
        try:
            await self.call(action, **fields)
        except Rejected as rejection:
            if expired is not None:
                assert rejection.expired is expired
            assert not self.errors
            return
        raise AssertionError('Expected a rejected command')

    async def sign_in(self, invite=None):
        credentials = dict(username=self.name, passphrase=self.password)
        if invite:
            result = await self.call('register', invite=invite, **credentials)
        else:
            result = await self.call('login', **credentials)
        assert result['username'] == self.name and len(result['fingerprint']) == 64
        return result['fingerprint']

    async def image(self, color):
        # Produce an actual JPEG using the browser's codec and synthetic canvas data.
        return await self.page.evaluate("""color => {
          const canvas = document.createElement('canvas');
          canvas.width = 96; canvas.height = 64;
          const ctx = canvas.getContext('2d');
          ctx.fillStyle = color; ctx.fillRect(0,0,96,64);
          ctx.fillStyle = '#fafafa'; ctx.fillRect(10,10,40,44);
          return canvas.toDataURL('image/jpeg', .82).split(',')[1];
        }""", color)

    async def history(self, room, before=0, saved=False, query=''):
        return await self.call('history', id=room, before=before, saved=saved, query=query)

    async def close(self):
        if self.context:
            await self.context.close()
            self.context = None
