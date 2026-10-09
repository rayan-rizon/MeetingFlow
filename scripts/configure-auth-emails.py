"""Apply branded hosted Auth email settings without printing credentials.

SUPABASE_ACCESS_TOKEN may be set, otherwise uses the existing macOS CLI keychain.
Pass --secrets-file only to replace SMTP credentials with a server-side env file.
"""
import argparse
import json
import os
from pathlib import Path
import subprocess
import urllib.request
parser=argparse.ArgumentParser();parser.add_argument('--secrets-file');args=parser.parse_args()
root=Path(__file__).resolve().parents[1]
project=(root/'supabase/.temp/project-ref').read_text().strip()
token=os.environ.get('SUPABASE_ACCESS_TOKEN') or subprocess.check_output(['security','find-generic-password','-s','Supabase CLI','-w'],text=True).strip()
url=f'https://api.supabase.com/v1/projects/{project}/config/auth'
headers={'Authorization':'Bearer '+token,'Content-Type':'application/json'}
old=json.load(urllib.request.urlopen(urllib.request.Request(url,headers=headers)))
config=json.loads((root/'supabase/templates/auth-email-config.json').read_text())
redirects=set(filter(None,old.get('uri_allow_list','').split(',')))
for origin in ['https://www.meetingflowapp.com','https://meetingflowapp.com']:
 redirects.update([origin+'/auth/callback',origin+'/auth/callback?**',origin+'/reset-password'])
config['uri_allow_list']=','.join(sorted(redirects))
if args.secrets_file:
 values=dict(line.strip().split('=',1) for line in Path(args.secrets_file).read_text().splitlines() if '=' in line)
 config.update(smtp_host='smtp.resend.com',smtp_port='465',smtp_user='resend',smtp_pass=values['RESEND_API_KEY'],smtp_admin_email='support@meetingflowapp.com',smtp_sender_name='Meeting Flow')
response=json.load(urllib.request.urlopen(urllib.request.Request(url,method='PATCH',headers=headers,data=json.dumps(config).encode())))
for field in config:
 if field=='smtp_pass':
  # Management API masks this value. Authentication is verified by an SMTP send.
  assert response.get(field), 'SMTP credential is not configured'
 else: assert response.get(field)==config[field], 'Configuration mismatch: '+field
print('Verified hosted auth templates, security notifications, redirect allowlist and SMTP settings.')
