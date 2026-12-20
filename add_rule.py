import os

base = os.path.join(os.environ['USERPROFILE'], '.config', 'opencode')
agents_path = os.path.join(base, 'AGENTS.md')

new_rule = """

---

## 14. Mobile App Building Rules (Non-Seeruta Projects Only)

### APK Building
- Never sign mobile app builds yourself
- Produce unsigned APK files only
- Leave signing to the user/operator
- Output should be a raw APK file without any signing process

### Scope
- This rule applies only to projects that are NOT the Seeruta app
- Seeruta app follows its own signing workflow if applicable
- For all other mobile projects, generate unsigned APKs

### Build Commands
- Use flutter build apk --release (unsigned)
- Do NOT use flutter build apk --release --split-per-abi unless requested
- Do NOT run any signing commands (jarsigner, apksigner, etc.)
- Output should be: app-release-unsigned.apk or similar unsigned variant

### Verification
- Verify the APK is unsigned using apksigner verify --print-certs
- Confirm no signature block is present
- Ensure the APK is installable (may require Unknown sources on device)

### User Responsibility
- The user will handle all signing processes
- User will manage keystore files and passwords
- User will handle Play Store/App Store submission signing
- Your role is ONLY to produce the unsigned APK

---

*This rule applies to all mobile app projects except Seeruta.*
"""

content = open(agents_path, 'r', encoding='utf-8').read()
content += new_rule
open(agents_path, 'w', encoding='utf-8').write(content)
print('Added mobile app building rules to global AGENTS.md')
print('New size:', os.path.getsize(agents_path))
"