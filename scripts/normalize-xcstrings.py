import json
import sys

catalogs = sys.argv[1:] or ['App/Resources/Localizable.xcstrings', 'App/Resources/InfoPlist.xcstrings', 'App/Dev/Resources/InfoPlist.xcstrings', 'App/QA/Resources/InfoPlist.xcstrings', 'App/Share/Resources/Localizable.xcstrings', 'App/Widget/Resources/Localizable.xcstrings', 'App/Widget/Resources/InfoPlist.xcstrings', 'App/Watch/Resources/Localizable.xcstrings', 'App/Watch/Resources/InfoPlist.xcstrings'] + [
    f'Packages/LedgerKit/Sources/{t}/Resources/Localizable.xcstrings' for t in ['LedgerDomain', 'LedgerPersistence', 'LedgerSync']]
for path in catalogs:
    with open(path, encoding='utf-8') as file:
        text = file.read()
    try:
        canonical = json.dumps(json.loads(text), ensure_ascii=False, indent=2, separators=(',', ': '), sort_keys=True) + '\n'
    except ValueError:
        continue
    if canonical != text:
        with open(path, 'w', encoding='utf-8') as file:
            file.write(canonical)
        print(f'normalized {path}')
