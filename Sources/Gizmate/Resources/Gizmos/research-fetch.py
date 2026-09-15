# /// script
# requires-python = ">=3.10"
# dependencies = []
# ///
"""Bounded source retrieval for the Research Assistant's ordinary fetch operation."""
import hashlib
from html.parser import HTMLParser
import json
import os
from pathlib import Path
from urllib.parse import urlsplit
from urllib.request import Request, urlopen

class ReadableHTML(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.text, self.title, self.hidden = [], [], []
        self.in_title = False
    def handle_starttag(self, tag, attrs):
        if tag in ('script', 'style', 'noscript', 'svg'):
            self.hidden.append(tag)
        if tag == 'title':
            self.in_title = True
        if tag in ('p', 'div', 'br', 'li', 'h1', 'h2', 'h3'):
            self.text.append('\n')
    def handle_endtag(self, tag):
        if self.hidden and tag == self.hidden[-1]:
            self.hidden.pop()
        if tag == 'title':
            self.in_title = False
    def handle_data(self, data):
        if self.in_title:
            self.title.append(data)
        if not self.hidden:
            self.text.append(data)

request = json.loads(Path(os.environ['GIZMO_INPUT_FILE']).read_text())
urls = request['inputs']['urls']
if len(urls) > 20:
    raise ValueError('Fetch at most 20 URLs at a time.')
content, rows = [], []
for index, original in enumerate(urls):
    url = original.strip()
    identifier = hashlib.sha256(f'{index}:{url}'.encode()).hexdigest()[:20]
    values = {'title': '', 'url': url, 'status': 'error', 'error': ''}
    try:
        parsed = urlsplit(url)
        if parsed.scheme not in ('http', 'https') or not parsed.hostname or parsed.username or parsed.password:
            raise ValueError('Supply an HTTP(S) URL without embedded credentials.')
        with urlopen(Request(url, headers={'User-Agent': 'Gizmate-Research/2.0', 'Accept': 'text/html,text/plain,application/json'}), timeout=8) as response:
            final_url = response.geturl()
            if urlsplit(final_url).scheme not in ('http', 'https'):
                raise ValueError('The redirect did not lead to an HTTP(S) source.')
            raw = response.read(1_048_577)
            if len(raw) > 1_048_576:
                raise ValueError('Source exceeds the 1 MB retrieval limit.')
            media = response.headers.get_content_type()
            if not (media.startswith('text/') or media in ('application/json', 'application/xhtml+xml')):
                raise ValueError('This source is not readable text or HTML.')
            decoded = raw.decode(response.headers.get_content_charset() or 'utf-8', errors='replace')
            title = ''
            if media in ('text/html', 'application/xhtml+xml'):
                parser = ReadableHTML()
                parser.feed(decoded)
                title = ' '.join(' '.join(parser.title).split())
                decoded = '\n'.join(line.strip() for line in ''.join(parser.text).splitlines() if line.strip())
            clipped = len(decoded) > 40000
            decoded = decoded[:40000]
            values.update(title=title or final_url, url=final_url, status='retrieved (truncated)' if clipped else 'retrieved')
            content.append({'id': identifier, 'type': 'record', 'label': values['title'], 'value': {'title': values['title'], 'url': final_url, 'requestedURL': url, 'text': decoded, 'truncated': clipped}})
    except Exception as error:
        values['error'] = str(error)[:300]
    rows.append({'id': identifier, 'values': values})
sources = {'columns': [{'name': name, 'type': 'text'} for name in ('title', 'url', 'status', 'error')], 'rows': rows}
Path(os.environ['GIZMO_RESULT_FILE']).write_text(json.dumps({'outputs': {'content': content, 'sources': sources}}))
print(f'Retrieved {len(content)} of {len(urls)} sources.')
