# Before publishing

Run through this before every push to the public repository or any
build shared outside your own devices.

1. LJSpeech: public domain. Nothing else recorded goes into a voice.
2. CMUdict: NOTICE carries its copyright notice; every voice bundle has
   `cmudict-LICENSE`.
3. NOTICE covers every Apache 2.0 piece (today: the REAPER port).
4. No GPL, LGPL or AGPL code is copied, linked or imported, including
   by tools and teacher scripts:
   `git ls-files '*.py' | xargs grep -hE '^\s*(import|from) '` and check
   each package's license.
5. No Apple voice output, DECtalk output or other restricted audio in the
   repository or in anything derived from it.
6. No blob over 1 MB, no secrets, no device identifiers.
7. The voice name never uses the speaker's name.
