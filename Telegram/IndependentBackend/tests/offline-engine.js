// Disposable native UI exercise only. The production target does not bundle Tests/.
// No requests, storage or authentication. Do not enter real account information.
(() => {
  'use strict';
  const emit = message => window.webkit.messageHandlers.native.postMessage(message);
  const me = {username: 'pilot', fingerprint: 'A1'.repeat(32)};
  const pal = {username: 'orbit', fingerprint: 'B2'.repeat(32)};
  const now = Math.floor(Date.now()/1000);
  let rooms = [], posts = new Map(), peers = new Map(), images = new Map();
  function add(id, title, kind, owner) {
    rooms.push({id, title, kind, owner, count:2, unread:0, last:0, sender:'',
      canPost:kind !== 'channel' || owner === me.username, muted:false});
    peers.set(id,[me,pal]); posts.set(id,[]);
    return {id};
  }
  function append(id, sender, text, image = '') {
    const r = rooms.find(row => row.id === id);
    r.last++; r.sender=sender; if (sender !== me.username) r.unread++;
    posts.get(id).push({id:r.last,date:now + r.last,sender,text,image:!!image,saved:false});
    if (image) images.set(id+'/'+r.last,image);
    return {id:r.last};
  }
  function init() {
    rooms = []; posts.clear(); peers.clear(); images.clear();
    add(0,'@orbit','direct','');
    add(1,'Workshop','group','pilot');
    add(2,'Dispatches','channel','orbit');
    add(3,'Bulletin','channel','pilot');
    append(0,'orbit','Are we meeting at the usual place?');
    append(0,'pilot','Yes, same table by the window.');
    append(0,'orbit','☕');
    append(1,'orbit','Share a photo here.');
    append(2,'orbit','Members can read. Only the owner can publish.');
  }
  function handle(op,a) {
    const r = rooms.find(row=>row.id===a.id);
    const members = peers.get(a.id);
    const approval = a.id + '/' + (members?.length || 0);
    switch (op) {
      case 'register': case 'login': init(); return me;
      case 'logout': rooms=[]; images.clear(); posts.clear(); return {};
      case 'list': return {...me, rooms, paired:true, alerts:[]};
      case 'history':
        return {posts:posts.get(a.id).filter(p=>(!a.saved || p.saved) &&
          p.text.toLowerCase().includes(a.query.toLowerCase())),more:false};
      case 'members': return {members,approval};
      case 'send':
        if (!r.canPost) throw Error('Only owners can publish.');
        if (a.approval!==approval) return {confirm:true,members,approval};
        return append(r.id,me.username,a.text,a.image);
      case 'photo': return {image:images.get(a.id+'/'+a.post)};
      case 'bookmark': posts.get(a.id).find(p=>p.id===a.post).saved=a.saved; return {};
      case 'read': r.unread=0; return {};
      case 'create': return add(rooms.at(-1).id+1,a.title,a.kind,me.username);
      case 'join': return add(rooms.at(-1).id+1,'Joined group','group',pal.username);
      case 'invite': return {code:'Q'.repeat(43)};
      case 'mute': r.muted=a.muted; return {};
      case 'remove': peers.set(a.id,members.filter(m=>m.username!==a.username)); r.count--; return {};
      case 'leave': rooms=rooms.filter(row=>row.id!==a.id); return {};
      default: throw Error('Unsupported fixture action');
    }
  }
  window.pairCall = (id,op,args) => {
    try {
      if (op === 'send' && args.text === '/expire') {
        emit({action:'result',id,ok:false,sessionExpired:true,error:'Sign in again.'});
        return;
      }
      emit({action:'result',id,ok:true,value:handle(op,args)});
    } catch (e) { emit({action:'result',id,ok:false,error:e.message}); }
  };
  emit({action:'ready',id:'ready'});
})();
