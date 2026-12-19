#!/usr/bin/env python3
"""Writes ios/Runner/<language>.lproj/Localizable.strings: the text iOS shows for Telegram's push
notifications. Telegram sends a key (loc-key) and arguments (loc-args) rather than
finished text; iOS looks the key up in this file. Keys and argument order follow
https://core.telegram.org/api/push-updates. `{1}` is the first argument.

The Chinese is here; the other languages are in push_strings_i18n.py.

Run from the project root:  python3 tool/gen_push_strings.py
"""
import os
import re

T = {}

# Private chats: {1} is the sender.
for key, text in {
    'MESSAGE_TEXT': '{1}：{2}',
    'MESSAGE_NOTEXT': '{1} 给你发了一条消息',
    'MESSAGES': '{1} 给你发了一组图片',
    'MESSAGE_AUDIO': '{1} 给你发了一条语音',
    'MESSAGE_CONTACT': '{1} 给你分享了联系人 {2}',
    'MESSAGE_DOC': '{1} 给你发了一个文件',
    'MESSAGE_DOCS': '{1} 给你发了 {2} 个文件',
    'MESSAGE_FWDS': '{1} 给你转发了 {2} 条消息',
    'MESSAGE_GAME': '{1} 邀请你玩 {2}',
    'MESSAGE_GAME_SCORE': '{1} 在游戏 {2} 中得了 {3} 分',
    'MESSAGE_GEO': '{1} 给你发了一个位置',
    'MESSAGE_GEOLIVE': '{1} 给你分享了实时位置',
    'MESSAGE_GIF': '{1} 给你发了一个 GIF',
    'MESSAGE_GIFTCODE': '{1} 送了你 {2} 的 Telegram Premium',
    'MESSAGE_GIVEAWAY': '{1} 给你发了抽奖：{2} 份 {3} 个月的 Premium',
    'MESSAGE_GIVEAWAY_STARS': '{1} 给你发了抽奖：{3} 颗星星',
    'MESSAGE_INVOICE': '{1} 给你发了账单：{2}',
    'MESSAGE_PAID_MEDIA': '{1} 给你发了付费内容（{2} 颗星星）',
    'MESSAGE_PHOTO': '{1} 给你发了一张图片',
    'MESSAGE_PHOTOS': '{1} 给你发了 {2} 张图片',
    'MESSAGE_PHOTO_SECRET': '{1} 给你发了一张阅后即焚的图片',
    'MESSAGE_PLAYLIST': '{1} 给你发了 {2} 个音频',
    'MESSAGE_POLL': '{1} 给你发了投票 {2}',
    'MESSAGE_QUIZ': '{1} 给你发了答题 {2}',
    'MESSAGE_RECURRING_PAY': '{1} 向你收取了 {2}',
    'MESSAGE_ROUND': '{1} 给你发了一条视频留言',
    'MESSAGE_SAME_WALLPAPER': '{1} 为这个对话设置了相同的壁纸',
    'MESSAGE_SCREENSHOT': '{1} 截取了屏幕',
    'MESSAGE_STARGIFT': '{1} 送了你一份价值 {2} 颗星星的礼物',
    'MESSAGE_STARGIFT_UNPACK_UPGRADE': '{1} 拆开了你帮忙升级的礼物',
    'MESSAGE_STARGIFT_UPGRADE': '{1} 升级了你的礼物',
    'MESSAGE_STICKER': '{1} 给你发了贴纸 {2}',
    'MESSAGE_STORY': '{1} 给你分享了一条动态',
    'MESSAGE_STORY_MENTION': '{1} 在动态里提到了你',
    'MESSAGE_SUGGEST_BIRTHDAY': '{1} 建议你填写生日',
    'MESSAGE_TODO': '{1} 给你发了清单 {2}',
    'MESSAGE_UNIQUE_STARGIFT': '{1} 转送了你一份礼物',
    'MESSAGE_VIDEO': '{1} 给你发了一个视频',
    'MESSAGE_VIDEOS': '{1} 给你发了 {2} 个视频',
    'MESSAGE_VIDEO_SECRET': '{1} 给你发了一个阅后即焚的视频',
    'MESSAGE_WALLPAPER': '{1} 为这个对话设置了新壁纸',
}.items():
    T[key] = text

# Channels: {1} is the channel (or the author).
for key, text in {
    'CHANNEL_MESSAGE_TEXT': '{1}：{2}',
    'CHANNEL_MESSAGE_NOTEXT': '{1} 发布了一条消息',
    'CHANNEL_MESSAGES': '{1} 发布了一组图片',
    'CHANNEL_MESSAGE_AUDIO': '{1} 发布了一条语音',
    'CHANNEL_MESSAGE_CONTACT': '{1} 发布了联系人 {2}',
    'CHANNEL_MESSAGE_DOC': '{1} 发布了一个文件',
    'CHANNEL_MESSAGE_DOCS': '{1} 发布了 {2} 个文件',
    'CHANNEL_MESSAGE_FWDS': '{1} 转发了 {2} 条消息',
    'CHANNEL_MESSAGE_GAME': '{1} 邀请你玩 {2}',
    'CHANNEL_MESSAGE_GAME_SCORE': '{1} 在游戏 {2} 中得了 {3} 分',
    'CHANNEL_MESSAGE_GEO': '{1} 发布了一个位置',
    'CHANNEL_MESSAGE_GEOLIVE': '{1} 发布了实时位置',
    'CHANNEL_MESSAGE_GIF': '{1} 发布了一个 GIF',
    'CHANNEL_MESSAGE_GIVEAWAY': '{1} 发布了抽奖：{2} 份 {3} 个月的 Premium',
    'CHANNEL_MESSAGE_GIVEAWAY_STARS': '{1} 发布了抽奖：{3} 颗星星',
    'CHANNEL_MESSAGE_PAID_MEDIA': '{1} 发布了付费内容（{2} 颗星星）',
    'CHANNEL_MESSAGE_PHOTO': '{1} 发布了一张图片',
    'CHANNEL_MESSAGE_PHOTOS': '{1} 发布了 {2} 张图片',
    'CHANNEL_MESSAGE_PLAYLIST': '{1} 发布了 {2} 个音频',
    'CHANNEL_MESSAGE_POLL': '{1} 发布了投票 {2}',
    'CHANNEL_MESSAGE_QUIZ': '{1} 发布了答题 {2}',
    'CHANNEL_MESSAGE_ROUND': '{1} 发布了一条视频留言',
    'CHANNEL_MESSAGE_STICKER': '{1} 发布了贴纸 {2}',
    'CHANNEL_MESSAGE_STORY': '{1} 分享了一条动态',
    'CHANNEL_MESSAGE_TODO': '{1} 发布了清单 {2}',
    'CHANNEL_MESSAGE_TODO_APPEND': '{1} 添加了 {2} 项任务',
    'CHANNEL_MESSAGE_TODO_DONE': '{1} 更新了 {2} 项任务',
    'CHANNEL_MESSAGE_VIDEO': '{1} 发布了一个视频',
    'CHANNEL_MESSAGE_VIDEOS': '{1} 发布了 {2} 个视频',
}.items():
    T[key] = text

# Groups: {1} is the sender, {2} the group.
for key, text in {
    'CHAT_MESSAGE_TEXT': '{1} @ {2}：{3}',
    'CHAT_MESSAGE_NOTEXT': '{1} 在「{2}」发了一条消息',
    'CHAT_MESSAGES': '{1} 在「{2}」发了一组图片',
    'CHAT_MESSAGE_AUDIO': '{1} 在「{2}」发了一条语音',
    'CHAT_MESSAGE_CONTACT': '{1} 在「{2}」分享了联系人 {3}',
    'CHAT_MESSAGE_DOC': '{1} 在「{2}」发了一个文件',
    'CHAT_MESSAGE_DOCS': '{1} 在「{2}」发了 {3} 个文件',
    'CHAT_MESSAGE_FWDS': '{1} 在「{2}」转发了 {3} 条消息',
    'CHAT_MESSAGE_GAME': '{1} 邀请「{2}」玩 {3}',
    'CHAT_MESSAGE_GAME_SCORE': '{1} 在「{2}」的游戏 {3} 中得了 {4} 分',
    'CHAT_MESSAGE_GEO': '{1} 在「{2}」发了一个位置',
    'CHAT_MESSAGE_GEOLIVE': '{1} 在「{2}」分享了实时位置',
    'CHAT_MESSAGE_GIF': '{1} 在「{2}」发了一个 GIF',
    'CHAT_MESSAGE_GIVEAWAY': '{1} 在「{2}」发了抽奖：{3} 份 {4} 个月的 Premium',
    'CHAT_MESSAGE_GIVEAWAY_STARS': '{1} 在「{2}」发了抽奖：{4} 颗星星',
    'CHAT_MESSAGE_INVOICE': '{1} 在「{2}」发了账单：{3}',
    'CHAT_MESSAGE_PAID_MEDIA': '{1} 在「{2}」发了付费内容（{3} 颗星星）',
    'CHAT_MESSAGE_PHOTO': '{1} 在「{2}」发了一张图片',
    'CHAT_MESSAGE_PHOTOS': '{1} 在「{2}」发了 {3} 张图片',
    'CHAT_MESSAGE_PLAYLIST': '{1} 在「{2}」发了 {3} 个音频',
    'CHAT_MESSAGE_POLL': '{1} 在「{2}」发了投票 {3}',
    'CHAT_MESSAGE_QUIZ': '{1} 在「{2}」发了答题 {3}',
    'CHAT_MESSAGE_ROUND': '{1} 在「{2}」发了一条视频留言',
    'CHAT_MESSAGE_STICKER': '{1} 在「{2}」发了贴纸 {3}',
    'CHAT_MESSAGE_STORY': '「{1}」里有人分享了一条动态',
    'CHAT_MESSAGE_TODO': '{1} 在「{2}」发了清单 {3}',
    'CHAT_MESSAGE_TODO_APPEND': '{1} 在「{2}」添加了 {3} 项任务',
    'CHAT_MESSAGE_TODO_DONE': '{1} 在「{2}」更新了 {3} 项任务',
    'CHAT_MESSAGE_VIDEO': '{1} 在「{2}」发了一个视频',
    'CHAT_MESSAGE_VIDEOS': '{1} 在「{2}」发了 {3} 个视频',
    'CHAT_ADD_MEMBER': '{1} 邀请 {3} 加入了「{2}」',
    'CHAT_ADD_YOU': '{1} 邀请你加入「{2}」',
    'CHAT_CREATED': '{1} 邀请你加入「{2}」',
    'CHAT_DELETE_MEMBER': '{1} 把 {3} 移出了「{2}」',
    'CHAT_DELETE_YOU': '{1} 把你移出了「{2}」',
    'CHAT_JOINED': '{1} 加入了「{2}」',
    'CHAT_LEFT': '{1} 退出了「{2}」',
    'CHAT_RETURNED': '{1} 回到了「{2}」',
    'CHAT_REQ_JOINED': '{1} 已获准加入「{2}」',
    'CHAT_PHOTO_EDITED': '{1} 更换了「{2}」的头像',
    'CHAT_TITLE_EDITED': '{1} 把群名改成了「{2}」',
    'CHAT_VOICECHAT_START': '{1} 在「{2}」发起了语音聊天',
    'CHAT_VOICECHAT_END': '{1} 结束了「{2}」的语音聊天',
    'CHAT_VOICECHAT_INVITE': '{1} 邀请 {3} 加入「{2}」的语音聊天',
    'CHAT_VOICECHAT_INVITE_YOU': '{1} 邀请你加入「{2}」的语音聊天',
}.items():
    T[key] = text

# Reactions. In groups: {1} who, {2} group, {3} reaction, {4} what (if any).
# In private chats: {1} who, {2} reaction, {3} what (if any).
REACTED = {
    'AUDIO': '语音', 'DOC': '文件', 'GAME': '游戏', 'GEO': '位置', 'GEOLIVE': '实时位置', 'GIF': 'GIF',
    'GIVEAWAY': '抽奖', 'INVOICE': '账单', 'NOTEXT': '消息', 'PHOTO': '图片', 'ROUND': '视频留言', 'VIDEO': '视频',
    'PAID_MEDIA': '付费内容',
}
REACTED_NAMED = {'CONTACT': '联系人 {x} ', 'POLL': '投票 {x} ', 'QUIZ': '答题 {x} ', 'STICKER': '贴纸 {x} ', 'TEXT': '「{x}」', 'TODO': '清单 {x} '}
for kind, what in REACTED.items():
    T['CHAT_REACT_' + kind] = '{1} 在「{2}」对你的%s回应了 {3}' % what
    if kind != 'PAID_MEDIA':
        T['REACT_' + kind] = '{1} 对你的%s回应了 {2}' % what
for kind, what in REACTED_NAMED.items():
    T['CHAT_REACT_' + kind] = '{1} 在「{2}」对你的%s回应了 {3}' % what.replace('{x}', '{4}')
    T['REACT_' + kind] = '{1} 对你的%s回应了 {2}' % what.replace('{x}', '{3}')
T['REACT_STORY'] = '{1} 对你的动态回应了 {2}'
T['REACT_HIDDEN'] = '有人回应了你的消息'
T['REACT_STORY_HIDDEN'] = '有人回应了你的动态'

# Pinned messages come with two or three arguments depending on whether it happened
# in a group, under the same key. Only {1}, who pinned, means the same in both, so
# nothing else is used: a format that reads a missing argument would be garbage.
for kind, what in {
    'AUDIO': '一条语音', 'CONTACT': '一个联系人', 'DOC': '一个文件', 'GAME': '一个游戏', 'GAME_SCORE': '一条游戏得分',
    'GEO': '一个位置', 'GEOLIVE': '一个实时位置', 'GIF': '一个 GIF', 'GIVEAWAY': '一个抽奖', 'INVOICE': '一张账单',
    'NOTEXT': '一条消息', 'PAID_MEDIA': '一条付费内容', 'PHOTO': '一张图片', 'POLL': '一个投票', 'QUIZ': '一个答题',
    'ROUND': '一条视频留言', 'STICKER': '一张贴纸', 'TEXT': '一条消息', 'TODO': '一个清单', 'VIDEO': '一个视频',
}.items():
    T['PINNED_' + kind] = '{1} 置顶了%s' % what

# Everything else.
T.update({
    'AUTH_REGION': '有新设备登录了你的账号：{1}，位置：{2}',
    'AUTH_UNKNOWN': '有新设备登录了你的账号：{1}',
    'OAUTH_REQUEST': '{1} 请求登录，来自 {2}',
    'CONTACT_JOINED': '{1} 加入了 Telegram',
    'PHONE_CALL_REQUEST': '{1} 正在呼叫你',
    'PHONE_CALL_MISSED': '你错过了 {1} 的来电',
    'CONF_CALL_MISSED': '你错过了 {1} 的来电',
    'ENCRYPTED_MESSAGE': '你有一条新消息',
    'ENCRYPTION_ACCEPT': '你有一条新消息',
    'ENCRYPTION_REQUEST': '你有一条新消息',
    'LOCKED_MESSAGE': '你有一条新消息',
    'STORY_NOTEXT': '发布了一条动态',
    'STORY_LIVE': '开始了直播',
    'STORY_HIDDEN_AUTHOR': '有人发布了一条新动态',
    'DC_UPDATE': '打开应用以更新连接设置',
})


def to_ios(text):
    out = text.replace('%', '%%')
    for n in range(1, 10):
        out = out.replace('{%d}' % n, '%%%d$@' % n)
    return out.replace('\\', '\\\\').replace('"', '\\"')


def main():
    from push_strings_i18n import LANGUAGES, build

    runner = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'ios', 'Runner')
    args = re.compile(r'\{(\d)\}')
    texts = {'zh-Hans': T}
    for folder, lang in LANGUAGES.items():
        built = build(lang)
        missing, extra = sorted(set(T) - set(built)), sorted(set(built) - set(T))
        assert not missing and not extra, (folder, missing, extra)
        # Only arguments the Chinese reads: some keys come with fewer of them.
        for key, text in built.items():
            assert set(args.findall(text)) <= set(args.findall(T[key])), (folder, key, text)
        texts[folder] = built
    for folder, t in texts.items():
        path = os.path.join(runner, folder + '.lproj', 'Localizable.strings')
        os.makedirs(os.path.dirname(path), exist_ok=True)
        lines = [
            '/* Text of Telegram push notifications, by loc-key. Generated by tool/gen_push_strings.py; edit that file, not this one. */',
            '',
        ]
        lines += ['"%s" = "%s";' % (key, to_ios(t[key])) for key in sorted(t)]
        with open(path, 'w', encoding='utf-8') as f:
            f.write('\n'.join(lines) + '\n')
    print('wrote %d keys in %d languages' % (len(T), len(texts)))


if __name__ == '__main__':
    main()
