"""A test CRM for the app: the real CRM code on an empty throwaway database, a few TEST tickets, no live keys.

    python serve.py <CRM checkout without .env> [port]

Run it with the Python of the CRM (custom-support-stack/.venv). Then:
  /?__test=1   signs the test agent in          /__reset   makes the tickets again
  /__shell     every kind of link and question  /__form   a long form
  /?__test=1&__show=<id>  the inbox with one of its windows open (ids: modal-backdrop in dashboard.html)
  /__down/1  "/" answers 502 (the CRM is being updated), /__down/0 ends it
  /__push/<key>  what the CRM sends Apple for that ticket (keys: see TICKETS), /__state/<key> how it stands
  /__signout/1 the app's own calls find nobody signed in, /__signout/0 ends it
Every request is written to hits.log in the temporary folder it prints.
"""
import json, os, sys, tempfile, time, uuid
from datetime import datetime, timedelta, timezone
from pathlib import Path

TREE = Path(sys.argv[1]).resolve(); PORT = int(sys.argv[2]) if len(sys.argv) > 2 else 5098
if (TREE / '.env').exists():
    sys.exit('This checkout has a .env (live keys). Use one without.')
TMP = Path(tempfile.gettempdir()) / f'crm-app-check-{PORT}'; TMP.mkdir(exist_ok=True)
DB = TMP / 'crm.db'; DB.unlink(missing_ok=True)
os.environ.update(COOKIE_SECURE='false', SECRET_KEY='local-check-only', DATABASE_URL=f'sqlite:///{DB.as_posix()}',
                  ATTACHMENT_FILES_ORIGIN=f'http://127.0.0.1:{PORT}')
os.chdir(TREE); sys.path.insert(0, str(TREE))

from flask import Response, jsonify, redirect, request, send_file
from flask_login import current_user, login_user, logout_user
from PIL import Image, ImageDraw
from app import apns, create_app, push
from app.extensions import csrf, db, socketio
from app.models import Agent, Attachment, CannedResponse, Conversation, Customer, Message, Store
from app.realtime import emit
from app.settings_store import add_category

app = create_app()
Image.init()
FLAGS = {'down': 0, 'signout': 0}
TICKETS = [('chat', 'Live chat', 'web_chat', 1), ('swipe', 'Swipe me', 'email', 2), ('email', 'Broken clasp on my strap', 'email', 3)] + [
    (f'x{i}', f'Ticket number {i}', 'email', 5 + i * 7) for i in range(1, 13)]
IDS = {}


def picture(name, text, colour):
    im = Image.new('RGB', (1200, 900), colour); d = ImageDraw.Draw(im)
    d.ellipse((360, 180, 840, 720), fill='white', outline='black', width=14); d.text((40, 40), text, fill='white', font_size=70)
    im.save(TMP / name); return TMP / name


def files():
    pages = []
    for n in (1, 2):
        im = Image.new('RGB', (1240, 1754), 'white'); d = ImageDraw.Draw(im)
        d.text((120, 140), f'TEST PDF page {n}', fill='black', font_size=90); d.rectangle((120, 300, 1120, 900), outline='black', width=6); pages.append(im)
    pages[0].save(TMP / 'size-guide.pdf', save_all=True, append_images=pages[1:])
    return picture('watch-front.jpg', 'TEST PHOTO 1', (60, 90, 120)), picture('strap-back.jpg', 'TEST PHOTO 2', (120, 70, 50)), TMP / 'size-guide.pdf'


def seed():
    db.drop_all(); db.create_all(); IDS.clear()
    agent = Agent(email='preview@example.com', name='Preview Tester', role='admin'); agent.set_password('local-check-only'); db.session.add(agent)
    db.session.add(Store(key='strapify', name='Strapify', support_email='support@example.com'))
    for title, body in [('TEST Photos received', 'Thank you for the photos.')] + [(f'TEST Answer {i}', f'Answer number {i}.') for i in range(1, 15)]:
        db.session.add(CannedResponse(title=title, grp='TEST', body=body))
    cust = Customer(name='TEST Chris'); db.session.add(cust); db.session.flush()
    now = datetime.now(timezone.utc); photo1, photo2, pdf = files()

    def message(c, mins, sender, body, attach=(), html=None):
        m = Message(conversation_id=c.id, sender=sender, body=body, extra={'html': html} if html else {},
                    agent_id=agent.id if sender == 'support' else None, created_at=now - timedelta(minutes=mins))
        db.session.add(m); db.session.flush()
        for kind, path, mime in attach:
            db.session.add(Attachment(message_id=m.id, type=kind, filename=path.name, mime_type=mime, stored_url=str(path), size_bytes=path.stat().st_size))

    for key, subject, channel, mins in TICKETS:
        c = Conversation(customer_id=cust.id, channel=channel, subject='TEST ' + subject, status='open', participant_id='chris@example.com',
                         channel_thread_id=uuid.uuid4().hex, created_at=now - timedelta(minutes=mins + 60),
                         last_message_at=now - timedelta(minutes=mins), last_inbound_at=now - timedelta(minutes=mins))
        db.session.add(c); db.session.flush(); IDS[key] = str(c.id)
        if key == 'swipe':          # an urgent one, so Undo has something to put back
            c.priority_rank, c.priority_reason, c.flags = 20, 'Warranty claim', {'form_category': 'warranty'}
        if key == 'email':
            message(c, 30, 'customer', 'Hi, the clasp on my strap broke. Photos and the form are attached. Thanks, Chris',
                    [('image', photo1, 'image/jpeg'), ('image', photo2, 'image/jpeg'), ('file', pdf, 'application/pdf')],
                    '<p>Hi,</p><p>the <b>clasp</b> on my strap broke. Photos and the form are attached.</p><p>Thanks,<br>Chris</p>')
            message(c, 20, 'support', 'Hi Chris, thanks for the photos.', html='<p>Hi Chris,</p><p>thanks for the photos.</p>')
        message(c, mins, 'customer', f'{subject}: where is my order?')
    db.session.commit(); add_category('TEST Returns')


@app.before_request
def hooks():
    if request.path.startswith('/static/'): return None
    with open(TMP / 'hits.log', 'a', encoding='utf-8') as f:
        body = request.get_data(as_text=True) if request.method in ('POST', 'PATCH', 'PUT') and (request.content_length or 0) < 4000 else ''
        f.write(f"{time.strftime('%H:%M:%S')} {request.method} {request.full_path} signed-in={current_user.is_authenticated} {(request.user_agent.string or '')[-40:]} {body}\n")
    if FLAGS['signout'] and request.path.startswith('/api/v1/me/'): logout_user()
    if FLAGS['down'] and request.path == '/': return Response('<h1>502 Bad Gateway</h1>', status=502)
    if request.args.get('__test') and not current_user.is_authenticated:
        login_user(Agent.query.filter_by(email='preview@example.com').first(), remember=True)


@app.after_request
def show_window(answer):
    which = request.args.get('__show', '')
    if which.replace('-', '').isalnum() and answer.mimetype == 'text/html':
        answer.set_data(answer.get_data(as_text=True) + f"<script>addEventListener('load', () => setTimeout(() => {{ document.getElementById('{which}').hidden = false }}, 900))</script>")
    return answer


@app.get('/__down/<int:on>')
def down(on): FLAGS['down'] = on; return 'ok'


@app.get('/__signout/<int:on>')
def signout(on): FLAGS['signout'] = on; return 'ok'


@app.get('/__reset')
def reset(): seed(); return jsonify(IDS)


@app.get('/__state/<key>')
def state(key):
    c = db.session.get(Conversation, uuid.UUID(IDS[key])); return jsonify(status=c.status, rank=c.priority_rank, snoozed=str(c.snoozed_until))


@app.get('/__push/<key>')
def pushed(key):
    got = []; real = push.notify, push.push_enabled
    push.notify = lambda app_, agent, event, payload, **kw: got.append(payload); push.push_enabled = lambda: True
    try: emit._send_web_push(db.session.get(Conversation, uuid.UUID(IDS[key])), 'message', 'Where is my order?', False, None)
    finally: push.notify, push.push_enabled = real
    return jsonify(apns.build_request(got[0])[1])


@app.get('/__label.pdf')
def label():
    if not current_user.is_authenticated: return Response('<h1>Sign in to the CRM</h1>', status=401)
    return send_file(TMP / 'size-guide.pdf', mimetype='application/pdf', download_name='label-TEST.pdf')


@app.get('/__slip')
def slip():
    if not current_user.is_authenticated: return redirect('/login')
    return '<!doctype html><meta name=viewport content="width=device-width"><title>Packing slip</title><h1>TEST slip page</h1><p>An ordinary page of our own.</p><button onclick="window.print()">Print this page</button>'


SHELL = '''<!doctype html><html><head><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1"><title>Shell checks</title>
<style>body{font:17px system-ui;padding:14px}a,button{display:block;width:100%;box-sizing:border-box;margin:5px 0;padding:9px;border:1px solid #999;border-radius:8px;background:#eee;color:#000;text-decoration:none;font:inherit;text-align:left}#out{font-size:13px;white-space:pre-wrap}</style></head><body>
<b id=out>ready</b>
<a href="/__label.pdf" target=_blank rel="noopener">own pdf link</a>
<a href="/__slip" target=_blank rel="noopener">own page link</a>
<a href="FILE" target=_blank rel="noopener noreferrer">customer file link</a>
<button onclick="fetch('/healthz').then(r=>r.json()).then(()=>{window.open('/__label.pdf','_blank','noopener');say('open after wait')})">open after wait</button>
<button onclick="const u=window.URL.createObjectURL(new Blob(['<h1>picked photo</h1>'],{type:'text/html'}));const w=window.open(u,'_blank');say('blob window '+!!w)">blob window</button>
<button onclick="const a=document.createElement('a');a.href=window.URL.createObjectURL(new Blob(['hello'],{type:'text/plain'}));a.download='claim-TEST.txt';document.body.appendChild(a);a.click();a.remove();say('download clicked')">blob download</button>
<button onclick="say('prompt '+JSON.stringify(prompt('Reason?','damaged')))">ask a question</button>
<button onclick="say('confirm '+confirm('Really?'))">confirm</button>
<button onclick="const f=document.createElement('iframe');f.style.cssText='position:fixed;width:0;height:0;border:0;visibility:hidden';document.body.appendChild(f);f.srcdoc='<h1>TEST email to print</h1><p>'+'words '.repeat(3000)+'</p>';f.onload=()=>{f.contentWindow.onafterprint=()=>say('afterprint');f.contentWindow.print();say('print called')}">email as pdf</button>
<button onclick="say('vibrate '+(navigator.vibrate?navigator.vibrate(15):'none'))">buzz</button>
<script>const say=t=>document.getElementById('out').textContent=t</script></body></html>'''


@app.get('/__shell')
def shell():
    att = Attachment.query.filter_by(filename='size-guide.pdf').first()
    return SHELL.replace('FILE', f'http://127.0.0.1:{PORT}/api/v1/attachments/{att.id}')


@app.get('/__form')
def form():
    rows = ''.join(f'<p><label>Box {i}<br><input type=text aria-label="Box {i}"></label></p>' for i in range(1, 31))
    return ('<!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1"><title>Long form</title>'
            '<style>body{font:17px system-ui;margin:0;padding:14px 60px 14px 14px}input{font:inherit;width:100%;padding:8px;box-sizing:border-box}</style>' + rows)


def always_fresh(inner):
    """The live CRM lets a phone keep its scripts for good (a new version has a new address). Here they change all the time."""
    def run(env, start):
        def answer(status, headers, *more):
            if env.get('PATH_INFO', '').startswith('/static/'):
                headers = [h for h in headers if h[0].lower() != 'cache-control'] + [('Cache-Control', 'no-store')]
            return start(status, headers, *more)
        return inner(env, answer)
    return run


app.wsgi_app = always_fresh(app.wsgi_app)
with app.app_context(): seed()
(TMP / 'hits.log').write_text('')
print('test CRM on port', PORT, 'log', TMP / 'hits.log', flush=True)
socketio.run(app, host='127.0.0.1', port=PORT, allow_unsafe_werkzeug=True)
