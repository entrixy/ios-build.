"""Label a genuine packaged IPA for installation without claiming UI acceptance."""
import hashlib
import json
from pathlib import Path


def mark_candidate(folder):
    report_path = folder/'package.json'
    report = json.loads(report_path.read_text())
    filename = report['filename']
    if Path(filename).name != filename or not filename.endswith('.ipa'):
        raise ValueError('Expected a local IPA filename')
    data = (folder/filename).read_bytes()
    if len(data) != report['bytes'] or hashlib.sha256(data).hexdigest() != report['sha256']:
        raise ValueError('Install candidate does not match the verified package')
    report['application_acceptance'] = 'pending'
    report['complete_application_checks_passed'] = False
    report['known_unresolved_issues'] = [
        'Repeated replacement of a backup in the simulator Files picker hangs; physical iPhone behavior is unconfirmed.'
    ]
    report_path.write_text(json.dumps(report,indent=2)+'\n')
    (folder/'TEST-STATUS.txt').write_text(
        'INSTALL CANDIDATE: APPLICATION ACCEPTANCE IS PENDING\n'
        'This IPA is not the completed audited release. Full hosted/UI acceptance is still required.\n'
        'Known issue: replacing an existing backup hangs in the simulator Files picker.\n'
        'Physical installation, update, calls and hardware control are unconfirmed.\n\n'
        'УСТАНОВОЧНЫЙ КАНДИДАТ: ПОЛНАЯ ПРИЁМКА НЕ ЗАВЕРШЕНА\n'
        'Это не окончательный проверенный выпуск. Полный набор проверок ещё обязателен.\n'
        'Известная ошибка: замена существующей копии зависает в диалоге «Файлы» симулятора.\n'
        'Поведение на iPhone, установка и обновление, звонки и физические устройства не подтверждены.\n'
    )


if __name__ == '__main__':
    mark_candidate(Path('.local-checks/ci/iphone11'))
