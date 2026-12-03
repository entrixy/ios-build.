# iOS project
Read IOS_WORK_CONTEXT.md and README.md before work. Preserve the source baseline
manifest. This is the nanny app, not Entrixy or the parent PWA. Keep all development
here, outside live webroot/Android directories. Existing /home/tyotya/AGENTS.md rules
apply. Do not add secrets, user cookies or Google/APNs/signing credentials to Git.
Before claiming iOS functionality, run native macOS checks; Flutter tests mock the
native view and cannot prove Swift compilation, background geo or push delivery.
Unavailable bridge capabilities must remain false until actually integrated.
Use isolated fixtures and mock delivery; never create QA messages/orders on live
accounts or queue entries which production crons might process.
