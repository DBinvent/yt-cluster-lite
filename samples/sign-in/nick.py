# SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
# Your function for public.profile (nick.sql), in the sandbox: each nick asked for is given to its user or refused, the
# answer written beside it. The rules are yours: change `why_not`.
ALLOWED = 'abcdefghijklmnopqrstuvwxyz0123456789-_'


def why_not(c, nick, user):
    """why the user may not have it; '' - it may"""
    if len(nick) < 3 or len(nick) > 20:
        return 'not allowed'
    for ch in nick:
        if ch not in ALLOWED:
            return 'not allowed'
    c.execute("select user_id from public.nick where nick = %s", (nick,))
    r = c.fetchone()
    if r is not None and r[0] != user:
        return 'taken'
    return ''


c = DB.cursor()
# the ones that ask, and the ones that say `approved` of a nick that was not given to them
c.execute("""select p.user_id, lower(p.nick) from public.profile p left join public.nick n on n.user_id = p.user_id
    where p.answer = '' or p.answer = 'approved' and n.nick is distinct from lower(p.nick) limit 100""")
for user, nick in c.fetchall():
    answer = why_not(c, nick, user)
    if answer == '':
        c.execute("""insert into public.nick (nick, user_id) values (%s, %s)
            on conflict (user_id) do update set nick = excluded.nick""", (nick, user))
        answer = 'approved'
    c.execute("update public.profile set answer = %s where user_id = %s", (answer, user))
    print(user + ' ' + nick + ': ' + answer)
DB.commit()
