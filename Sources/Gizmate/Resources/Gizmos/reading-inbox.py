# /// script
# requires-python = ">=3.10"
# dependencies = []
# ///
"""Ordinary versioned app operations. Model summaries require an explicit store step."""
import copy
import json
import os
from pathlib import Path
import uuid
from urllib.parse import urlsplit

request = json.loads(Path(os.environ['GIZMO_INPUT_FILE']).read_text())
state = copy.deepcopy(request.get('state'))
if not isinstance(state, dict):
    raise ValueError('Open Reading Inbox as an app instance before running this operation.')
inputs = request['inputs']
operation = request['operationID']
items = state['items']
message = ''

def find(identifier):
    item = next((item for item in items if item['id'] == identifier), None)
    if item is None:
        raise ValueError('That reading item no longer exists. Select an item again.')
    return item

def url_value(value):
    value = value.strip()
    if value and urlsplit(value).scheme not in ('http', 'https'):
        raise ValueError('Links must use HTTP or HTTPS.')
    return value

def select(item):
    state['selectedID'] = item['id']
    state['editor'] = {key: item[key] for key in ('id', 'title', 'text', 'url', 'version')}

def add(title, text, url='', attachments=None):
    if len(items) >= 500:
        raise ValueError('This inbox holds at most 500 items.')
    item = {'id': str(uuid.uuid4()), 'title': title.strip() or text[:80] or url or 'Untitled', 'text': text[:100000], 'url': url, 'attachments': attachments or [], 'summary': '', 'version': 1}
    items.append(item)
    select(item)

if operation == 'add':
    title, text, url = inputs.get('title', '').strip(), inputs.get('text', '').strip(), url_value(inputs.get('url', ''))
    files = inputs.get('files', [])
    if not text and not url and not files:
        raise ValueError('Add some text, a link, or a file.')
    if text or url:
        add(title, text, url)
    for file in files:
        path = Path(file['path'])
        # The coordinator already imports these inputs; state keeps their durable paths.
        body = ''
        if path.suffix.lower() in ('.txt', '.md', '.markdown', '.csv', '.json', '.html', '.htm', '.log'):
            with path.open('rb') as handle:
                body = handle.read(100000).decode('utf-8', errors='replace')
        add(file.get('name') or path.name, body, attachments=[file])
    message = 'Added to your inbox.'
elif operation == 'search':
    state['query'] = inputs.get('query', '')
    query = state['query'].casefold()
    count = sum(query in (item['title'] + ' ' + item['text'] + ' ' + item['url'] + ' ' + item['summary']).casefold() for item in items)
    message = f'{count} matching items.'
elif operation == 'select':
    select(find(inputs['itemID']))
    message = 'Ready to edit.'
elif operation == 'edit':
    item = find(inputs['itemID'])
    if item['version'] != inputs['version']:
        raise ValueError('This item changed after you selected it. Select it again before saving.')
    item.update(title=inputs['title'].strip() or 'Untitled', text=inputs['text'][:100000], url=url_value(inputs.get('url', '')), summary='', version=item['version'] + 1)
    select(item)
    message = 'Changes saved. Summarize again to update the summary.'
elif operation == 'remove':
    item = find(inputs['itemID'])
    items.remove(item)
    if state['selectedID'] == item['id']:
        state['selectedID'] = ''
        state['editor'] = {'id': '', 'title': '', 'text': '', 'url': '', 'version': 0}
    message = 'Item removed.'
elif operation == 'storeSummary':
    target = inputs['target']
    item = find(target['id'])
    if item['version'] != target['version']:
        raise ValueError('The item changed after this summary was generated. Summarize the current item again.')
    item.update(summary=inputs['summary'], version=item['version'] + 1)
    if state['selectedID'] == item['id']:
        select(item)
    message = 'Summary saved to this item.'
elif operation != 'run':
    raise ValueError('Unknown inbox operation.')
state['message'] = message
selected = next((item for item in items if item['id'] == state['selectedID']), {})
Path(os.environ['GIZMO_RESULT_FILE']).write_text(json.dumps({'outputs': {'selected': selected, 'message': message}, 'state': state}))
