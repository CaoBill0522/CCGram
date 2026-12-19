// Telegram's own ads in channels are sponsored messages, which a client has to
// ask for (getChatSponsoredMessages); CCGram never does, so they never show.
// What is left are posts the channel itself is paid to publish. To Telegram
// those are ordinary messages, so they can only be told by the marks channels
// put on them.

const _words = '广告|推广|赞助|廣告|推廣|贊助|реклама|ad|ads|advert|advertisement|sponsored|promo|promotion';

/// A tag of its own: #广告, #推广, #ad… but not #广告合作 (the "advertise
/// with us" line under ordinary posts) or #adobe.
final _tag = RegExp('#($_words)(?![\\p{L}\\p{N}_])', caseSensitive: false, unicode: true);

/// A label in brackets: 【广告】, [推广], （赞助）, [AD].
final _label = RegExp('[【\\[［(（「〔]\\s*($_words)\\s*[】\\]］)）」〕]', caseSensitive: false, unicode: true);

/// A post that opens by saying so: "广告：…", "📢 推广 | …". Only at the very
/// start: further down, "广告：@someone" is a channel's contact line.
final _lead = RegExp('^[^\\p{L}\\p{N}]{0,4}($_words)\\s*[:：|｜]', caseSensitive: false, unicode: true);

/// Whether a channel post's [text] (or caption) marks it as a paid post.
bool looksLikeAd(String text) => _tag.hasMatch(text) || _label.hasMatch(text) || _lead.hasMatch(text);
