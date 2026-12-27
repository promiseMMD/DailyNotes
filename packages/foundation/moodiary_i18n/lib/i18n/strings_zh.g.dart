///
/// Generated file. Do not edit.
///
// coverage:ignore-file
// ignore_for_file: type=lint, unused_import
// dart format off

part of 'strings.g.dart';

// Path: <root>
typedef TranslationsZh = Translations; // ignore: unused_element
class Translations with BaseTranslations<AppLocale, Translations> {
	/// Returns the current translations of the given [context].
	///
	/// Usage:
	/// final l10n = Translations.of(context);
	static Translations of(BuildContext context) => InheritedLocaleData.of<AppLocale, Translations>(context).translations;

	/// You can call this constructor and build your own translation instance of this locale.
	/// Constructing via the enum [AppLocale.build] is preferred.
	Translations({Map<String, Node>? overrides, PluralResolver? cardinalResolver, PluralResolver? ordinalResolver, TranslationMetadata<AppLocale, Translations>? meta})
		: assert(overrides == null, 'Set "translation_overrides: true" in order to enable this feature.'),
		  _meta = meta ?? TranslationMetadata(
		    locale: AppLocale.zh,
		    overrides: overrides ?? {},
		    cardinalResolver: cardinalResolver,
		    ordinalResolver: ordinalResolver,
		  );

	/// Metadata for the translations of <zh>.
	final TranslationMetadata<AppLocale, Translations> _meta;
	@override TranslationMetadata<AppLocale, Translations> get $meta => _meta;

	late final Translations _root = this; // ignore: unused_field

	Translations $copyWith({TranslationMetadata<AppLocale, Translations>? meta}) => Translations(meta: meta ?? this.$meta);

	// Translations
	late final Translations$app$zh app = Translations$app$zh.internal(_root);
	late final Translations$assistant$zh assistant = Translations$assistant$zh.internal(_root);
	late final Translations$common$zh common = Translations$common$zh.internal(_root);
	late final Translations$dailynotes$zh dailynotes = Translations$dailynotes$zh.internal(_root);
	late final Translations$dailynotesNavigation$zh dailynotesNavigation = Translations$dailynotesNavigation$zh.internal(_root);
	late final Translations$diary$zh diary = Translations$diary$zh.internal(_root);
	late final Translations$editor$zh editor = Translations$editor$zh.internal(_root);
	late final Translations$export$zh export = Translations$export$zh.internal(_root);
	late final Translations$insights$zh insights = Translations$insights$zh.internal(_root);
	late final Translations$lock$zh lock = Translations$lock$zh.internal(_root);
	late final Translations$media$zh media = Translations$media$zh.internal(_root);
	late final Translations$month$zh month = Translations$month$zh.internal(_root);
	late final Translations$picker$zh picker = Translations$picker$zh.internal(_root);
	late final Translations$share$zh share = Translations$share$zh.internal(_root);
	late final Translations$storage$zh storage = Translations$storage$zh.internal(_root);
	late final Translations$sync$zh sync = Translations$sync$zh.internal(_root);
	late final Translations$ui$zh ui = Translations$ui$zh.internal(_root);
}

// Path: app
class Translations$app$zh {
	Translations$app$zh.internal(this._root);

	final Translations _root; // ignore: unused_field

	// Translations

	/// zh: '心情配色'
	String get moodColors => '心情配色';

	/// zh: '经典'
	String get moodPaletteClassic => '经典';

	/// zh: '默认'
	String get moodPaletteDefault => '默认';

	/// zh: '蓝橙'
	String get moodPaletteBlueOrange => '蓝橙';

	/// zh: '色盲友好'
	String get moodPaletteColorblind => '色盲友好';

	/// zh: '主题色'
	String get accentTitle => '主题色';

	/// zh: '默认'
	String get accentNeutral => '默认';

	/// zh: '壁纸取色'
	String get accentSystem => '壁纸取色';

	/// zh: '自定义配色'
	String get accentCustomTitle => '自定义配色';

	/// zh: '强调'
	String get accentGroupAccent => '强调';

	/// zh: '表面'
	String get accentGroupSurface => '表面';

	/// zh: '语义'
	String get accentGroupSemantic => '语义';

	/// zh: '选取的颜色'
	String get accentSeed => '选取的颜色';

	/// zh: '语言'
	String get language => '语言';

	/// zh: '日记'
	String get homeNavigatorDiary => '日记';

	/// zh: '助手'
	String get homeNavigatorAssistant => '助手';

	/// zh: '新建日记'
	String get homePageAddDiaryButton => '新建日记';

	/// zh: '分类已被删除，已切回全部'
	String get categoryDeletedReset => '分类已被删除，已切回全部';

	/// zh: '设置'
	String get homeNavigatorSetting => '设置';

	/// zh: '跟随系统'
	String get languageSystem => '跟随系统';

	/// zh: '简体中文'
	String get languageSimplifiedChinese => '简体中文';

	/// zh: 'English'
	String get languageEnglish => 'English';

	/// zh: '设置'
	String get settingsTitle => '设置';

	/// zh: '数据'
	String get sectionData => '数据';

	/// zh: '回收站'
	String get recycle => '回收站';

	/// zh: '数据同步与备份'
	String get syncBackup => '数据同步与备份';

	/// zh: '分类管理'
	String get categoryManager => '分类管理';

	/// zh: '常用地点'
	String get placeManager => '常用地点';

	/// zh: '足迹'
	String get mapTitle => '足迹';

	/// zh: '显示'
	String get sectionDisplay => '显示';

	/// zh: '日记设置'
	String get diarySettings => '日记设置';

	/// zh: '主题模式'
	String get themeMode => '主题模式';

	/// zh: '字体样式'
	String get fontStyle => '字体样式';

	/// zh: '隐私'
	String get sectionPrivacy => '隐私';

	/// zh: '访问控制'
	String get privacyAccessControl => '访问控制';

	/// zh: '屏幕内容保护'
	String get privacyScreen => '屏幕内容保护';

	/// zh: '后台隐私保护'
	String get backgroundPrivacy => '后台隐私保护';

	/// zh: '退到后台时遮罩内容'
	String get backgroundPrivacySubtitle => '退到后台时遮罩内容';

	/// zh: '更多'
	String get sectionMore => '更多';

	/// zh: '关于'
	String get about => '关于';

	/// zh: '第三方服务'
	String get services => '第三方服务';

	/// zh: '跟随系统'
	String get themeModeSystem => '跟随系统';

	/// zh: '浅色'
	String get themeModeLight => '浅色';

	/// zh: '深色'
	String get themeModeDark => '深色';

	/// zh: '已选 {count}'
	String homeSelected({required Object count}) => '已选 ${count}';

	/// zh: '删除所选日记？'
	String get homeDeleteTitle => '删除所选日记？';

	/// zh: '已选 {count} 篇，将移入回收站，可在回收站恢复。'
	String homeDeleteMessage({required Object count}) => '已选 ${count} 篇，将移入回收站，可在回收站恢复。';

	/// zh: '没有可删除的日记'
	String get homeNothingToDelete => '没有可删除的日记';

	/// zh: '已移入回收站（{count} 篇）'
	String homeMovedToRecycle({required Object count}) => '已移入回收站（${count} 篇）';

	/// zh: '已移入回收站 {moved} 篇，{remaining} 篇未移入，可重试。'
	String homeRecyclePartial({required Object moved, required Object remaining}) => '已移入回收站 ${moved} 篇，${remaining} 篇未移入，可重试。';

	/// zh: '检查更新'
	String get aboutCheckUpdate => '检查更新';

	/// zh: '当前已是最新版本'
	String get aboutUpToDate => '当前已是最新版本';

	/// zh: '发现新版本 {version}'
	String aboutUpdateAvailable({required Object version}) => '发现新版本 ${version}';

	/// zh: '前往下载'
	String get aboutUpdateDownload => '前往下载';

	/// zh: '检查更新失败，请稍后重试'
	String get aboutUpdateFailed => '检查更新失败，请稍后重试';

	/// zh: '源码仓库'
	String get aboutSource => '源码仓库';

	/// zh: '开源许可'
	String get aboutLicenses => '开源许可';

	/// zh: '隐私政策'
	String get aboutPrivacy => '隐私政策';

	/// zh: '字体'
	String get fontTitle => '字体';

	/// zh: '导入 ttf / otf 字体，长按可删除'
	String get fontImportSubtitle => '导入 ttf / otf 字体，长按可删除';

	/// zh: '预览'
	String get fontPreview => '预览';

	/// zh: '字号跟随系统设置，App 内不再单独提供'
	String get fontPreviewSubtitle => '字号跟随系统设置，App 内不再单独提供';

	/// zh: '系统'
	String get fontSystem => '系统';

	/// zh: '删除字体'
	String get fontDeleteTitle => '删除字体';

	/// zh: '确认删除字体「{name}」吗？'
	String fontDeleteMessage({required Object name}) => '确认删除字体「${name}」吗？';

	/// zh: '可变'
	String get fontVariable => '可变';

	/// zh: '添加'
	String get fontAdd => '添加';

	/// zh: '八月的忧愁'
	String get fontPreviewTitle => '八月的忧愁';

	/// zh: '黄水塘里游着白鸭， 高粱梗油青的刚高过头， 这跳动的心怎样安插， 田里一窄条路，八月里这忧愁？ 天是昨夜雨洗过的，山岗 照着太阳又留一片影； 羊跟着放羊的转进村庄， 一大棵树荫下罩着井，又像是心！ 从没有人说过八月什么话， 夏天过去了，也不到秋天。 但我望着田垄，土墙上的瓜， 仍不明白生活同梦怎样的连牵。'
	String get fontPreviewText => '黄水塘里游着白鸭，\n高粱梗油青的刚高过头，\n这跳动的心怎样安插，\n田里一窄条路，八月里这忧愁？\n天是昨夜雨洗过的，山岗\n照着太阳又留一片影；\n羊跟着放羊的转进村庄，\n一大棵树荫下罩着井，又像是心！\n从没有人说过八月什么话，\n夏天过去了，也不到秋天。\n但我望着田垄，土墙上的瓜，\n仍不明白生活同梦怎样的连牵。';

	/// zh: '编辑器'
	String get diaryPrefsEditor => '编辑器';

	/// zh: '首行缩进'
	String get firstLineIndent => '首行缩进';

	/// zh: '展示写作时长'
	String get showWritingTime => '展示写作时长';

	/// zh: '展示字数统计'
	String get showWordCount => '展示字数统计';

	/// zh: '天气与位置'
	String get diaryPrefsWeather => '天气与位置';

	/// zh: '自动记录天气'
	String get autoWeather => '自动记录天气';

	/// zh: '新建日记时从和风天气获取'
	String get autoWeatherSubtitle => '新建日记时从和风天气获取';

	/// zh: '自动记录位置'
	String get autoPosition => '自动记录位置';

	/// zh: '新建日记时从和风天气获取所在城市'
	String get autoPositionSubtitle => '新建日记时从和风天气获取所在城市';

	/// zh: '自动匹配常用地点'
	String get autoNearestPlace => '自动匹配常用地点';

	/// zh: '新建日记时若在某个常用地点附近，就记为该地点而不是城市'
	String get autoNearestPlaceSubtitle => '新建日记时若在某个常用地点附近，就记为该地点而不是城市';

	/// zh: '需先配置和风天气'
	String get qweatherRequired => '需先配置和风天气';

	/// zh: '在此填入您自有的第三方服务凭证，启用 AI 助手、天气与地图等能力。所有凭证仅保存在本机。'
	String get servicesIntro => '在此填入您自有的第三方服务凭证，启用 AI 助手、天气与地图等能力。所有凭证仅保存在本机。';

	/// zh: 'AI 助手'
	String get servicesAssistant => 'AI 助手';

	/// zh: '模型下载'
	String get servicesModelDownload => '模型下载';

	/// zh: 'Hugging Face 下载源'
	String get servicesHfEndpoint => 'Hugging Face 下载源';

	/// zh: '官方'
	String get servicesHfOfficial => '官方';

	/// zh: '自定义地址'
	String get servicesHfCustomAddress => '自定义地址';

	/// zh: '填写兼容 Hugging Face 的站点'
	String get servicesHfCustomHint => '填写兼容 Hugging Face 的站点';

	/// zh: '只填根地址，模型路径会自动拼接'
	String get servicesHfEndpointHelp => '只填根地址，模型路径会自动拼接';

	/// zh: '下载失败，可在「模型下载」中更换下载源'
	String get servicesModelDownloadFailed => '下载失败，可在「模型下载」中更换下载源';

	/// zh: '和风天气'
	String get servicesQweather => '和风天气';

	/// zh: 'devapi.qweather.com 或自定义'
	String get servicesQweatherHostHint => 'devapi.qweather.com 或自定义';

	/// zh: '地图'
	String get servicesMap => '地图';

	/// zh: '已保存'
	String get servicesSaved => '已保存';

	/// zh: '保存失败，请重试'
	String get servicesSaveFailed => '保存失败，请重试';

	/// zh: '语义检索'
	String get semanticTitle => '语义检索';

	/// zh: '嵌入模型'
	String get semanticModelTitle => '嵌入模型';

	/// zh: '未启用'
	String get semanticStateOff => '未启用';

	/// zh: '下载中 {percent}%'
	String semanticDownloading({required Object percent}) => '下载中 ${percent}%';

	/// zh: '校验模型中…'
	String get semanticVerifying => '校验模型中…';

	/// zh: '启用语义检索'
	String get semanticEnableTitle => '启用语义检索';

	/// zh: '下载并启用'
	String get semanticEnableConfirm => '下载并启用';

	/// zh: '已启用，索引在后台构建'
	String get semanticEnabled => '已启用，索引在后台构建';

	/// zh: '启用失败'
	String get semanticEnableFailed => '启用失败';

	/// zh: '停用语义检索'
	String get semanticDisableTitle => '停用语义检索';

	/// zh: '停用后语义索引数据将被清除，已下载的模型文件保留，可随时重新启用。'
	String get semanticDisableMessage => '停用后语义索引数据将被清除，已下载的模型文件保留，可随时重新启用。';

	/// zh: '停用'
	String get semanticDisableConfirm => '停用';

	/// zh: '重建语义索引'
	String get semanticRebuildTitle => '重建语义索引';

	/// zh: '索引异常或长期未更新时使用'
	String get semanticRebuildSubtitle => '索引异常或长期未更新时使用';

	/// zh: '已重嵌 {count} 篇日记'
	String semanticRebuildDone({required Object count}) => '已重嵌 ${count} 篇日记';

	/// zh: '选择嵌入模型'
	String get semanticPickTitle => '选择嵌入模型';

	/// zh: '将下载 {size} 的模型文件并重建语义索引，全部推理与索引都在本机完成，日记内容不会上传。'
	String semanticActivateDownloadMessage({required Object size}) => '将下载 ${size} 的模型文件并重建语义索引，全部推理与索引都在本机完成，日记内容不会上传。';

	/// zh: '启用后将重建语义索引。'
	String get semanticActivateLocalMessage => '启用后将重建语义索引。';

	/// zh: '删除模型文件'
	String get semanticDeleteTitle => '删除模型文件';

	/// zh: '删除已下载的模型文件，之后可重新下载。'
	String get semanticDeleteMessage => '删除已下载的模型文件，之后可重新下载。';

	/// zh: '删除'
	String get semanticDeleteConfirm => '删除';

	/// zh: '多语言，含蓄表达也能召回'
	String get semanticDescQwen3 => '多语言，含蓄表达也能召回';

	/// zh: '记录天数'
	String get dashJournalDays => '记录天数';

	/// zh: '总字数'
	String get dashWordCount => '总字数';

	/// zh: '分类数'
	String get dashCategoryCount => '分类数';

	/// zh: '标签数'
	String get dashTagCount => '标签数';

	/// zh: '我的'
	String get homeNavigatorMe => '我的';

	/// zh: '我的'
	String get meTitle => '我的';

	/// zh: '过去一年'
	String get meYearLabel => '过去一年';

	/// zh: '本月 {count} 篇'
	String meThisMonth({required Object count}) => '本月 ${count} 篇';

	/// zh: '连续 {count} 天'
	String meStreak({required Object count}) => '连续 ${count} 天';

	/// zh: '点一个格子看那天'
	String get meHeatmapHint => '点一个格子看那天';

	/// zh: '写下第一篇，点亮第一格'
	String get meHeatmapEmpty => '写下第一篇，点亮第一格';

	/// zh: '写作热力图'
	String get meHeatmapSemantics => '写作热力图';

	/// zh: '没有记录'
	String get meDayNothing => '没有记录';

	/// zh: '少'
	String get meLegendLess => '少';

	/// zh: '多'
	String get meLegendMore => '多';

	/// zh: '回顾'
	String get meSectionRecall => '回顾';

	/// zh: '管理'
	String get meSectionManage => '管理';

	/// zh: '日历'
	String get meCalendar => '日历';

	/// zh: '功能'
	String get sectionFeature => '功能';

	/// zh: '智能助手'
	String get assistantEntry => '智能助手';

	/// zh: '压测数据（调试）'
	String get stressTitle => '压测数据（调试）';

	/// zh: '批量生成或清除随机双链日记，用于图谱性能测试'
	String get stressSubtitle => '批量生成或清除随机双链日记，用于图谱性能测试';

	/// zh: '压测数据'
	String get stressDialogTitle => '压测数据';

	/// zh: '用于知识图谱等极限性能测试。每篇随机链接 {min}–{max} 篇其它日记，标题以「{prefix}」开头，可一键清除。'
	String stressDialogMessage({required Object min, required Object max, required Object prefix}) => '用于知识图谱等极限性能测试。每篇随机链接 ${min}–${max} 篇其它日记，标题以「${prefix}」开头，可一键清除。';

	/// zh: '清除压测'
	String get stressClear => '清除压测';

	/// zh: '生成'
	String get stressGenerate => '生成';

	/// zh: '生成数量'
	String get stressCountTitle => '生成数量';

	/// zh: '数量需在 {min}–{max} 之间'
	String stressCountRange({required Object min, required Object max}) => '数量需在 ${min}–${max} 之间';

	/// zh: '正在生成'
	String get stressGenerating => '正在生成';

	/// zh: '生成失败'
	String get stressGenerateFailed => '生成失败';

	/// zh: '已生成 {count} 篇双链日记'
	String stressGenerated({required Object count}) => '已生成 ${count} 篇双链日记';

	/// zh: '没有压测日记'
	String get stressEmpty => '没有压测日记';

	/// zh: '正在清除'
	String get stressClearing => '正在清除';

	/// zh: '清除失败'
	String get stressClearFailed => '清除失败';

	/// zh: '已清除 {count} 篇压测日记'
	String stressCleared({required Object count}) => '已清除 ${count} 篇压测日记';

	/// zh: '数据修复'
	String get repairTitle => '数据修复';

	/// zh: '检查并修复日记的衍生数据'
	String get repairSubtitle => '检查并修复日记的衍生数据';

	/// zh: '将扫描全部日记，重新生成卡片预览与媒体引用、清理失效分类并重建搜索索引，不会改动日记正文。'
	String get repairMessage => '将扫描全部日记，重新生成卡片预览与媒体引用、清理失效分类并重建搜索索引，不会改动日记正文。';

	/// zh: '开始修复'
	String get repairStart => '开始修复';

	/// zh: '正在修复数据...'
	String get repairRunning => '正在修复数据...';

	/// zh: '数据修复失败'
	String get repairFailed => '数据修复失败';

	/// zh: '共扫描 {count} 篇日记。'
	String repairScanned({required Object count}) => '共扫描 ${count} 篇日记。';

	/// zh: '所有数据正常，无需修复。'
	String get repairAllGood => '所有数据正常，无需修复。';

	/// zh: '修复 {count} 篇：'
	String repairFixed({required Object count}) => '修复 ${count} 篇：';

	/// zh: '· 卡片预览 {count} 篇'
	String repairFixedPreview({required Object count}) => '· 卡片预览 ${count} 篇';

	/// zh: '· 媒体引用 {count} 篇'
	String repairFixedMedia({required Object count}) => '· 媒体引用 ${count} 篇';

	/// zh: '· 失效分类 {count} 篇'
	String repairFixedOrphan({required Object count}) => '· 失效分类 ${count} 篇';

	/// zh: '搜索索引已重建（{count} 篇）。'
	String repairReindexed({required Object count}) => '搜索索引已重建（${count} 篇）。';

	/// zh: '修复完成'
	String get repairDoneTitle => '修复完成';

	/// zh: '好'
	String get repairOk => '好';

	/// zh: '图片优化'
	String get imageOptimizeTitle => '图片优化';

	/// zh: '转码旧的 HEIC 图片，补齐缩略图'
	String get imageOptimizeSubtitle => '转码旧的 HEIC 图片，补齐缩略图';

	/// zh: '日记里的 HEIC 图片会转成 JPG（原文件删除，正文引用一并更新），然后为所有图片补齐缩略图。图片多时需要几分钟，期间请不要退出。'
	String get imageOptimizeMessage => '日记里的 HEIC 图片会转成 JPG（原文件删除，正文引用一并更新），然后为所有图片补齐缩略图。图片多时需要几分钟，期间请不要退出。';

	/// zh: '开始'
	String get imageOptimizeStart => '开始';

	/// zh: '正在处理图片'
	String get imageOptimizeRunning => '正在处理图片';

	/// zh: '优化完成'
	String get imageOptimizeDoneTitle => '优化完成';

	/// zh: '共检查 {count} 张图片。'
	String imageOptimizeScanned({required Object count}) => '共检查 ${count} 张图片。';

	/// zh: 'HEIC 转为 JPG {count} 张。'
	String imageOptimizeConverted({required Object count}) => 'HEIC 转为 JPG ${count} 张。';

	/// zh: '转码失败 {count} 张（文件损坏或无法读取），已保持原样。'
	String imageOptimizeConvertFailed({required Object count}) => '转码失败 ${count} 张（文件损坏或无法读取），已保持原样。';

	/// zh: '缩略图已就绪。'
	String get imageOptimizeThumbs => '缩略图已就绪。';

	/// zh: '图片优化失败'
	String get imageOptimizeFailed => '图片优化失败';

	/// zh: '好'
	String get imageOptimizeOk => '好';

	/// zh: '字体名称获取失败'
	String get fontNameFailed => '字体名称获取失败';

	/// zh: '字体已存在'
	String get fontExists => '字体已存在';

	/// zh: '页面不存在'
	String get routeErrorTitle => '页面不存在';

	/// zh: '返回首页'
	String get routeErrorBackHome => '返回首页';
}

// Path: assistant
class Translations$assistant$zh {
	Translations$assistant$zh.internal(this._root);

	final Translations _root; // ignore: unused_field

	// Translations

	/// zh: '智能助手'
	String get settingFunctionAIAssistant => '智能助手';

	/// zh: '编辑'
	String get diaryEdit => '编辑';

	/// zh: '说点什么...'
	String get inputHint => '说点什么...';

	/// zh: '回到底部'
	String get scrollToBottom => '回到底部';

	/// zh: '发送'
	String get send => '发送';

	/// zh: '尚未配置可用的模型供应商，点击前往配置。'
	String get notConfiguredBanner => '尚未配置可用的模型供应商，点击前往配置。';

	/// zh: '请先在「模型供应商」中添加并选择一个可用的供应商。'
	String get needProvider => '请先在「模型供应商」中添加并选择一个可用的供应商。';

	/// zh: '请先在「模型供应商」中填写 API Key。'
	String get needApiKey => '请先在「模型供应商」中填写 API Key。';

	/// zh: 'AI 助手配置'
	String get settingTitle => 'AI 助手配置';

	/// zh: '已切换到 {model}'
	String modelSwitched({required Object model}) => '已切换到 ${model}';

	/// zh: '加载中…'
	String get providerEntryLoading => '加载中…';

	/// zh: '尚未添加供应商，点击去添加'
	String get providerEntryEmpty => '尚未添加供应商，点击去添加';

	/// zh: '已复制'
	String get copied => '已复制';

	/// zh: '复制'
	String get copyTooltip => '复制';

	/// zh: '阅读'
	String get readAnswer => '阅读';

	/// zh: '阅读回答'
	String get answerReaderTitle => '阅读回答';

	/// zh: '新对话'
	String get newChat => '新对话';

	/// zh: '压缩历史'
	String get menuCompactNow => '压缩历史';

	/// zh: '助手设置'
	String get menuSettings => '助手设置';

	/// zh: '已压缩较早的消息'
	String get compactedNow => '已压缩较早的消息';

	/// zh: '没有可压缩的内容'
	String get compactNothing => '没有可压缩的内容';

	/// zh: '压缩失败，请稍后再试'
	String get compactFailed => '压缩失败，请稍后再试';

	/// zh: '「{name}」缺少 API Key，点此填写'
	String providerKeyMissingBanner({required Object name}) => '「${name}」缺少 API Key，点此填写';

	/// zh: '原供应商已删除，正在用「{name}」回答，点此换一个'
	String providerMissingBanner({required Object name}) => '原供应商已删除，正在用「${name}」回答，点此换一个';

	/// zh: '切换模型'
	String get modelSwitchTitle => '切换模型';

	/// zh: '该模型不读图，历史中的 {count} 张图片会被跳过。'
	String modelSwitchNoImages({required Object count}) => '该模型不读图，历史中的 ${count} 张图片会被跳过。';

	/// zh: '已选的图片将被移除。'
	String get modelSwitchDropPending => '已选的图片将被移除。';

	/// zh: '该模型上下文更小，发送前会先压缩历史。'
	String get modelSwitchSmallerContext => '该模型上下文更小，发送前会先压缩历史。';

	/// zh: '仍要切换'
	String get modelSwitchConfirm => '仍要切换';

	/// zh: '还没有历史会话'
	String get historyEmpty => '还没有历史会话';

	/// zh: '今天'
	String get historyToday => '今天';

	/// zh: '近 7 天'
	String get historyLast7 => '近 7 天';

	/// zh: '更早'
	String get historyEarlier => '更早';

	/// zh: '未配置'
	String get historyModelUnset => '未配置';

	/// zh: '停止生成'
	String get stop => '停止生成';

	/// zh: '重新回答'
	String get regenerate => '重新回答';

	/// zh: '思考中…'
	String get thinking => '思考中…';

	/// zh: '协议'
	String get protocolTitle => '协议';

	/// zh: 'OpenAI /chat/completions'
	String get protocolOpenAiCompletions => 'OpenAI /chat/completions';

	/// zh: 'OpenAI /responses'
	String get protocolOpenAiResponses => 'OpenAI /responses';

	/// zh: 'Anthropic /messages'
	String get protocolAnthropicMessages => 'Anthropic /messages';

	/// zh: '从端点获取模型列表'
	String get modelListFetch => '从端点获取模型列表';

	/// zh: '请先填写 API Key'
	String get modelListNeedKey => '请先填写 API Key';

	/// zh: '可手动填写模型'
	String get modelListManualHint => '可手动填写模型';

	/// zh: '获取到 {count} 个模型'
	String modelListFetched({required Object count}) => '获取到 ${count} 个模型';

	/// zh: '连接超时'
	String get netTimeout => '连接超时';

	/// zh: '网络不可用，请检查连接'
	String get netUnreachable => '网络不可用，请检查连接';

	/// zh: '服务端返回 {code}'
	String netStatus({required Object code}) => '服务端返回 ${code}';

	/// zh: '返回的数据无法解析'
	String get netDecode => '返回的数据无法解析';

	/// zh: '请求失败'
	String get netUnknown => '请求失败';

	/// zh: '不思考'
	String get reasoningOff => '不思考';

	/// zh: '极低'
	String get reasoningLevelMinimal => '极低';

	/// zh: '低'
	String get reasoningLevelLow => '低';

	/// zh: '中'
	String get reasoningLevelMedium => '中';

	/// zh: '高'
	String get reasoningLevelHigh => '高';

	/// zh: '最高'
	String get reasoningLevelMax => '最高';

	/// zh: '已思考 {duration} 秒'
	String thoughtFor({required Object duration}) => '已思考 ${duration} 秒';

	/// zh: '工具'
	String get tool => '工具';

	/// zh: '工具按权限模式执行：读取直接跑，写入按模式确认。删除类操作请留意：日记会进回收站，记忆则是永久删除。'
	String get toolSectionNote => '工具按权限模式执行：读取直接跑，写入按模式确认。删除类操作请留意：日记会进回收站，记忆则是永久删除。';

	/// zh: '个性化'
	String get personalSectionTitle => '个性化';

	/// zh: '助手说明'
	String get notesTitle => '助手说明';

	/// zh: '未填写'
	String get notesEmpty => '未填写';

	/// zh: '写给助手的话，每次对话都会带上：怎么称呼你、偏好、忌讳。'
	String get notesLede => '写给助手的话，每次对话都会带上：怎么称呼你、偏好、忌讳。';

	/// zh: '说明'
	String get notesFieldLabel => '说明';

	/// zh: '已保存'
	String get notesSaved => '已保存';

	/// zh: '助手记忆'
	String get memoryTitle => '助手记忆';

	/// zh: '开启后助手才会记住你告诉它的事，只存在这台设备上'
	String get memoryTileSubtitle => '开启后助手才会记住你告诉它的事，只存在这台设备上';

	/// zh: '助手记下的关于你的事。只存在这台设备上，不会同步也不会进导出。'
	String get memoryLede => '助手记下的关于你的事。只存在这台设备上，不会同步也不会进导出。';

	/// zh: '搜索记忆'
	String get memorySearchHint => '搜索记忆';

	/// zh: '{date} · {source}'
	String memoryMeta({required Object date, required Object source}) => '${date} · ${source}';

	/// zh: '你说的'
	String get memorySourceSaid => '你说的';

	/// zh: '你让我记的'
	String get memorySourceAsked => '你让我记的';

	/// zh: '偏好'
	String get memoryKindPreference => '偏好';

	/// zh: '主题'
	String get memoryKindTheme => '主题';

	/// zh: '目标'
	String get memoryKindGoal => '目标';

	/// zh: '事实'
	String get memoryKindFact => '事实';

	/// zh: '删除这条记忆？'
	String get memoryDeleteTitle => '删除这条记忆？';

	/// zh: '「{text}」会被永久删除，助手之后不会再记得它。'
	String memoryDeleteMessage({required Object text}) => '「${text}」会被永久删除，助手之后不会再记得它。';

	/// zh: '清空全部记忆？'
	String get memoryClearTitle => '清空全部记忆？';

	/// zh: '助手记下的所有事都会被永久删除，无法恢复。'
	String get memoryClearMessage => '助手记下的所有事都会被永久删除，无法恢复。';

	/// zh: '全部清空'
	String get memoryClearConfirm => '全部清空';

	/// zh: '编辑'
	String get memoryEdit => '编辑';

	/// zh: '编辑记忆'
	String get memoryEditTitle => '编辑记忆';

	/// zh: '内容'
	String get memoryFieldText => '内容';

	/// zh: '类别'
	String get memoryFieldKind => '类别';

	/// zh: '还没有记忆'
	String get memoryEmpty => '还没有记忆';

	/// zh: '聊天时说一句「记住……」，或者告诉助手你的习惯，它就会存下来。'
	String get memoryEmptyDes => '聊天时说一句「记住……」，或者告诉助手你的习惯，它就会存下来。';

	/// zh: '没有匹配的记忆'
	String get memoryNoMatch => '没有匹配的记忆';

	/// zh: '查找日记'
	String get toolSearchTitle => '查找日记';

	/// zh: '按关键词或含义查找你的本地日记，也能按时间范围和分类浏览。语义检索需先在设置中启用本地索引。'
	String get toolSearchDes => '按关键词或含义查找你的本地日记，也能按时间范围和分类浏览。语义检索需先在设置中启用本地索引。';

	/// zh: '读取日记全文'
	String get toolGetTitle => '读取日记全文';

	/// zh: '按 id 读取日记的完整内容，可一次读多篇。'
	String get toolGetDes => '按 id 读取日记的完整内容，可一次读多篇。';

	/// zh: '日记概览'
	String get toolOverviewTitle => '日记概览';

	/// zh: '统计日记总数、各分类篇数与时间跨度。'
	String get toolOverviewDes => '统计日记总数、各分类篇数与时间跨度。';

	/// zh: '创建日记'
	String get toolCreateTitle => '创建日记';

	/// zh: '按你的请求把内容保存为一篇新的本地日记。'
	String get toolCreateDes => '按你的请求把内容保存为一篇新的本地日记。';

	/// zh: '修改日记'
	String get toolUpdateTitle => '修改日记';

	/// zh: '按你的要求修改日记的标题、正文、心情或归类，可一次改多篇。'
	String get toolUpdateDes => '按你的要求修改日记的标题、正文、心情或归类，可一次改多篇。';

	/// zh: '删除日记'
	String get toolDeleteTitle => '删除日记';

	/// zh: '把指定日记移入回收站（可在回收站恢复），可一次删多篇。'
	String get toolDeleteDes => '把指定日记移入回收站（可在回收站恢复），可一次删多篇。';

	/// zh: '查看分类'
	String get toolListCategoriesTitle => '查看分类';

	/// zh: '列出你的全部日记分类。'
	String get toolListCategoriesDes => '列出你的全部日记分类。';

	/// zh: '创建分类'
	String get toolCreateCategoryTitle => '创建分类';

	/// zh: '新建日记分类。'
	String get toolCreateCategoryDes => '新建日记分类。';

	/// zh: '重命名分类'
	String get toolUpdateCategoryTitle => '重命名分类';

	/// zh: '修改分类的名称。'
	String get toolUpdateCategoryDes => '修改分类的名称。';

	/// zh: '删除分类'
	String get toolDeleteCategoryTitle => '删除分类';

	/// zh: '删除分类（仅当其下没有日记时）。'
	String get toolDeleteCategoryDes => '删除分类（仅当其下没有日记时）。';

	/// zh: '回忆记忆'
	String get toolRecallMemoryTitle => '回忆记忆';

	/// zh: '按需查找助手保存过的关于你的长期记忆，只在需要时调用。'
	String get toolRecallMemoryDes => '按需查找助手保存过的关于你的长期记忆，只在需要时调用。';

	/// zh: '记住事实'
	String get toolRememberTitle => '记住事实';

	/// zh: '把关于你的长期事实（稳定偏好 / 反复出现的主题 / 持续目标）保存下来，供日后对话记起。'
	String get toolRememberDes => '把关于你的长期事实（稳定偏好 / 反复出现的主题 / 持续目标）保存下来，供日后对话记起。';

	/// zh: '删除记忆'
	String get toolForgetTitle => '删除记忆';

	/// zh: '删除已保存的记忆。'
	String get toolForgetDes => '删除已保存的记忆。';

	/// zh: '运行脚本'
	String get toolJsTitle => '运行脚本';

	/// zh: '在隔离环境里运行一小段 JavaScript 做计算，无法联网，也读不到你的日记。'
	String get toolJsDes => '在隔离环境里运行一小段 JavaScript 做计算，无法联网，也读不到你的日记。';

	/// zh: '无返回值'
	String get toolJsEmpty => '无返回值';

	/// zh: '已折叠较早的消息以节省上下文'
	String get compactionNotice => '已折叠较早的消息以节省上下文';

	/// zh: '上下文摘要'
	String get compactionSheetTitle => '上下文摘要';

	/// zh: '为节省上下文，较早的消息已折叠成下面的摘要发送给模型。完整消息仍保留在本会话中，可随时向上翻看。'
	String get compactionSheetNote => '为节省上下文，较早的消息已折叠成下面的摘要发送给模型。完整消息仍保留在本会话中，可随时向上翻看。';

	/// zh: '恢复完整历史'
	String get compactionRestore => '恢复完整历史';

	/// zh: '使用前必读'
	String get disclaimerTitle => '使用前必读';

	/// zh: 'Moodiary 助手由第三方大语言模型驱动，使用前请知悉： • AI 生成的内容可能不准确、不完整甚至具有误导性，请勿将其作为医疗、心理、法律、财务等专业建议，或任何重要决策的依据。 • 发送消息后，你输入的内容会被发送给你所配置的模型供应商；当助手调用日记工具时，相关的本地日记摘要也会一并发送以生成回复。是否信任该供应商由你自行判断。 • 你的 API Key 仅保存在本机安全存储，不会上传到 Moodiary 的服务器。 继续使用即代表你已知悉并接受以上风险。'
	String get disclaimerContent => 'Moodiary 助手由第三方大语言模型驱动，使用前请知悉：\n\n• AI 生成的内容可能不准确、不完整甚至具有误导性，请勿将其作为医疗、心理、法律、财务等专业建议，或任何重要决策的依据。\n\n• 发送消息后，你输入的内容会被发送给你所配置的模型供应商；当助手调用日记工具时，相关的本地日记摘要也会一并发送以生成回复。是否信任该供应商由你自行判断。\n\n• 你的 API Key 仅保存在本机安全存储，不会上传到 Moodiary 的服务器。\n\n继续使用即代表你已知悉并接受以上风险。';

	/// zh: '同意并继续'
	String get disclaimerAgree => '同意并继续';

	/// zh: '暂不使用'
	String get disclaimerDecline => '暂不使用';

	/// zh: '需先同意免责声明才能使用助手'
	String get disclaimerGateTitle => '需先同意免责声明才能使用助手';

	/// zh: '查看免责声明'
	String get disclaimerGateAction => '查看免责声明';

	/// zh: '发送图片'
	String get toolSendImage => '发送图片';

	/// zh: '[图片]'
	String get imageMessageLabel => '[图片]';

	/// zh: '查看日记'
	String get citationRead => '查看日记';

	/// zh: '创建日记'
	String get citationCreated => '创建日记';

	/// zh: '修改日记'
	String get citationUpdated => '修改日记';

	/// zh: '删除日记'
	String get citationDeleted => '删除日记';

	/// zh: '{count} 篇'
	String citationCount({required Object count}) => '${count} 篇';

	/// zh: '早上好'
	String get emptyGreetingMorning => '早上好';

	/// zh: '下午好'
	String get emptyGreetingAfternoon => '下午好';

	/// zh: '晚上好'
	String get emptyGreetingEvening => '晚上好';

	/// zh: '想记录些什么？'
	String get emptySubtitle => '想记录些什么？';

	/// zh: '模型供应商'
	String get modelProviderTitle => '模型供应商';

	/// zh: '新增'
	String get modelProviderAdd => '新增';

	/// zh: '缺少 Key'
	String get modelProviderNoKey => '缺少 Key';

	/// zh: '还没有模型供应商'
	String get modelProviderEmptyTitle => '还没有模型供应商';

	/// zh: '点击右下角「新增」添加一个服务商'
	String get modelProviderEmptyHint => '点击右下角「新增」添加一个服务商';

	/// zh: '删除供应商'
	String get modelProviderDeleteTitle => '删除供应商';

	/// zh: '确定删除「{name}」？其 API Key 也会一并清除。'
	String modelProviderDeleteContent({required Object name}) => '确定删除「${name}」？其 API Key 也会一并清除。';

	/// zh: '{count} 个会话正在用它，之后会改用默认供应商回答。'
	String modelProviderDeleteAffects({required Object count}) => '${count} 个会话正在用它，之后会改用默认供应商回答。';

	/// zh: '已删除'
	String get modelProviderDeleted => '已删除';

	/// zh: '新增供应商'
	String get modelProviderEditNew => '新增供应商';

	/// zh: '编辑供应商'
	String get modelProviderEditEdit => '编辑供应商';

	/// zh: '例如 DeepSeek / 本地 Ollama'
	String get modelProviderNameHint => '例如 DeepSeek / 本地 Ollama';

	/// zh: 'baseUrl'
	String get modelProviderBaseUrl => 'baseUrl';

	/// zh: '留空使用该协议官方端点'
	String get modelProviderBaseUrlHint => '留空使用该协议官方端点';

	/// zh: 'API Key'
	String get modelProviderApiKey => 'API Key';

	/// zh: '已配置，留空保持不变'
	String get modelProviderApiKeyHintSet => '已配置，留空保持不变';

	/// zh: '粘贴 API Key'
	String get modelProviderApiKeyHintUnset => '粘贴 API Key';

	/// zh: '模型'
	String get modelProviderModel => '模型';

	/// zh: '请填写名称'
	String get modelProviderNeedName => '请填写名称';

	/// zh: '请填写模型'
	String get modelProviderNeedModel => '请填写模型';

	/// zh: '已保存'
	String get modelProviderSaved => '已保存';

	/// zh: '获取 API Key'
	String get modelProviderGetApiKey => '获取 API Key';

	/// zh: '选择供应商'
	String get llmPickerTitle => '选择供应商';

	/// zh: '手动填写供应商配置'
	String get llmPickerCustomDes => '手动填写供应商配置';

	/// zh: '刷新'
	String get llmPickerRefresh => '刷新';

	/// zh: '已更新'
	String get llmPickerRefreshed => '已更新';

	/// zh: '加载失败'
	String get llmPickerLoadFailed => '加载失败';

	/// zh: '{count} 个模型'
	String llmPickerModelCount({required Object count}) => '${count} 个模型';

	/// zh: '更新于 {time}'
	String llmPickerUpdatedAt({required Object time}) => '更新于 ${time}';

	/// zh: '暂无可用的预设供应商'
	String get llmPickerEmpty => '暂无可用的预设供应商';

	/// zh: '数据来自 models.dev'
	String get llmPickerDataSource => '数据来自 models.dev';

	/// zh: '搜索供应商'
	String get llmPickerSearchHint => '搜索供应商';

	/// zh: '选择模型'
	String get modelProviderPickModel => '选择模型';

	/// zh: '推理'
	String get modelProviderBadgeReasoning => '推理';

	/// zh: '视觉'
	String get modelProviderBadgeVision => '视觉';

	/// zh: '模型能力'
	String get modelProviderCapabilities => '模型能力';

	/// zh: '按模型实际能力开启，决定是否启用工具、思考模式、发送图片。'
	String get modelProviderCapabilitiesHint => '按模型实际能力开启，决定是否启用工具、思考模式、发送图片。';

	/// zh: '搜索模型'
	String get modelProviderSearchModelHint => '搜索模型';

	/// zh: '无匹配模型'
	String get modelProviderNoModelMatch => '无匹配模型';

	/// zh: '去填写'
	String get modelProviderFillKey => '去填写';

	/// zh: '管理供应商'
	String get modelProviderManage => '管理供应商';

	/// zh: '还没有模型目录'
	String get modelCatalogMissing => '还没有模型目录';

	/// zh: '下载模型目录'
	String get modelCatalogDownload => '下载模型目录';

	/// zh: '目录更新于 {time}'
	String modelCatalogUpdatedAt({required Object time}) => '目录更新于 ${time}';

	/// zh: '目录中已无此模型'
	String get modelNotInCatalog => '目录中已无此模型';

	/// zh: '加载中…'
	String get summaryLoading => '加载中…';

	/// zh: '未配置模型供应商'
	String get summaryNoProvider => '未配置模型供应商';

	/// zh: 'Key 已配置'
	String get summaryKeySet => 'Key 已配置';

	/// zh: 'Key 未配置'
	String get summaryKeyUnset => 'Key 未配置';

	/// zh: 'AI 助手配置'
	String get summaryTitle => 'AI 助手配置';

	/// zh: ' （出错：{error}）'
	String streamError({required Object error}) => '\n（出错：${error}）';

	/// zh: '（请求失败：{error}）'
	String requestFailed({required Object error}) => '（请求失败：${error}）';

	/// zh: '默认'
	String get modelProviderDefault => '默认';

	/// zh: '默认模型'
	String get modelProviderDefaultModel => '默认模型';

	/// zh: '共 {count} 个模型'
	String modelListCount({required Object count}) => '共 ${count} 个模型';

	/// zh: '更新列表'
	String get modelListUpdate => '更新列表';

	/// zh: '手动添加'
	String get modelListAdd => '手动添加';

	/// zh: '还没有可选模型'
	String get modelListEmpty => '还没有可选模型';

	/// zh: '已下线'
	String get modelDeprecated => '已下线';

	/// zh: '全屏编辑'
	String get composerFullscreen => '全屏编辑';

	/// zh: '参数'
	String get toolArgs => '参数';

	/// zh: '结果'
	String get toolResult => '结果';

	/// zh: '权限'
	String get permissionTitle => '权限';

	/// zh: '变更前确认'
	String get permissionConfirm => '变更前确认';

	/// zh: '新建、修改、删除前都会先问你'
	String get permissionConfirmDes => '新建、修改、删除前都会先问你';

	/// zh: '自动编辑'
	String get permissionAuto => '自动编辑';

	/// zh: '只在覆盖正文和永久删除前问你'
	String get permissionAutoDes => '只在覆盖正文和永久删除前问你';

	/// zh: '完全访问'
	String get permissionFull => '完全访问';

	/// zh: '所有操作直接执行，不再询问'
	String get permissionFullDes => '所有操作直接执行，不再询问';

	/// zh: '只影响本次对话'
	String get permissionSessionOnly => '只影响本次对话';

	/// zh: '跳过'
	String get approvalSkip => '跳过';

	/// zh: '或者直接回复'
	String get approvalOrReply => '或者直接回复';

	/// zh: '确认新建'
	String get approvalConfirmCreate => '确认新建';

	/// zh: '确认修改'
	String get approvalConfirmUpdate => '确认修改';

	/// zh: '确认修改 {count} 项'
	String approvalConfirmUpdateCount({required Object count}) => '确认修改 ${count} 项';

	/// zh: '覆盖正文'
	String get approvalOverwrite => '覆盖正文';

	/// zh: '移入回收站'
	String get approvalConfirmTrash => '移入回收站';

	/// zh: '删除'
	String get approvalConfirmDelete => '删除';

	/// zh: '记住'
	String get approvalConfirmRemember => '记住';

	/// zh: '标题'
	String get approvalFieldTitle => '标题';

	/// zh: '分类'
	String get approvalFieldCategory => '分类';

	/// zh: '正文'
	String get approvalFieldContent => '正文';

	/// zh: '名称'
	String get approvalFieldName => '名称';

	/// zh: '未分类'
	String get approvalNoCategory => '未分类';

	/// zh: '约 {count} 字'
	String approvalContentNew({required Object count}) => '约 ${count} 字';

	/// zh: '整篇重写，约 {from} 字 → {to} 字'
	String approvalContentRewrite({required Object from, required Object to}) => '整篇重写，约 ${from} 字 → ${to} 字';

	/// zh: '会覆盖现在的正文，没有历史版本可以退回'
	String get approvalOverwriteWarning => '会覆盖现在的正文，没有历史版本可以退回';

	/// zh: '删了就找不回来'
	String get approvalIrreversible => '删了就找不回来';

	/// zh: '{count} 篇'
	String approvalDiaryCount({required Object count}) => '${count} 篇';

	/// zh: '{count} 项'
	String approvalItemCount({required Object count}) => '${count} 项';

	/// zh: '分类改为 {name}'
	String approvalCategoryTo({required Object name}) => '分类改为 ${name}';

	/// zh: '还有 {count} 条'
	String approvalMore({required Object count}) => '还有 ${count} 条';

	/// zh: '等你确认'
	String get toolAwaitingConfirm => '等你确认';

	/// zh: '已跳过'
	String get toolSkipped => '已跳过';

	/// zh: '回复被截断'
	String get truncatedNotice => '回复被截断';

	/// zh: '继续'
	String get continueTurn => '继续';

	/// zh: '工具调用轮数用完了，换个问法或缩小范围再试'
	String get errorMaxTurns => '工具调用轮数用完了，换个问法或缩小范围再试';

	/// zh: '模型调用了一个不存在的工具'
	String get errorUnknownTool => '模型调用了一个不存在的工具';

	/// zh: '已停止'
	String get errorCancelled => '已停止';

	/// zh: '已完成'
	String get toolDone => '已完成';

	/// zh: '未成功'
	String get toolFailed => '未成功';

	/// zh: '无结果'
	String get toolNoMatch => '无结果';

	/// zh: '{count} 篇'
	String toolMatched({required Object count}) => '${count} 篇';

	/// zh: '{count} 篇全文'
	String toolRead({required Object count}) => '${count} 篇全文';

	/// zh: '{count} 项'
	String toolListed({required Object count}) => '${count} 项';

	/// zh: '无标题'
	String get toolUntitled => '无标题';

	/// zh: '已更新'
	String get toolUpdated => '已更新';

	/// zh: '已移入回收站'
	String get toolTrashed => '已移入回收站';

	/// zh: '{count} 篇已移入回收站'
	String toolTrashedCount({required Object count}) => '${count} 篇已移入回收站';

	/// zh: '{count} 篇'
	String toolBatchDiaries({required Object count}) => '${count} 篇';

	/// zh: '{count} 项'
	String toolBatchItems({required Object count}) => '${count} 项';

	/// zh: '已删除'
	String get toolDeleted => '已删除';

	/// zh: '预览版助手仅发送你在当前对话中输入的文字及对话历史；不读取日记、笔记、待办或记忆，不执行数据修改。知识检索与整理审核尚未开放。'
	String get dailyNotesPreviewNotice => '预览版助手仅发送你在当前对话中输入的文字及对话历史；不读取日记、笔记、待办或记忆，不执行数据修改。知识检索与整理审核尚未开放。';
}

// Path: common
class Translations$common$zh {
	Translations$common$zh.internal(this._root);

	final Translations _root; // ignore: unused_field

	// Translations

	/// zh: '确认'
	String get ok => '确认';

	/// zh: '晴'
	String get weatherSunny => '晴';

	/// zh: '多云'
	String get weatherCloudy => '多云';

	/// zh: '阴'
	String get weatherOvercast => '阴';

	/// zh: '阵雨'
	String get weatherShowerRain => '阵雨';

	/// zh: '小雨'
	String get weatherLightRain => '小雨';

	/// zh: '中雨'
	String get weatherModerateRain => '中雨';

	/// zh: '大雨'
	String get weatherHeavyRain => '大雨';

	/// zh: '暴雨'
	String get weatherStorm => '暴雨';

	/// zh: '雷阵雨'
	String get weatherThundershower => '雷阵雨';

	/// zh: '小雪'
	String get weatherLightSnow => '小雪';

	/// zh: '大雪'
	String get weatherHeavySnow => '大雪';

	/// zh: '雨夹雪'
	String get weatherSleet => '雨夹雪';

	/// zh: '雾'
	String get weatherFoggy => '雾';

	/// zh: '霾'
	String get weatherHaze => '霾';

	/// zh: '热'
	String get weatherHot => '热';

	/// zh: '冷'
	String get weatherCold => '冷';

	/// zh: '取消'
	String get cancel => '取消';

	/// zh: '更多'
	String get more => '更多';

	/// zh: '自定义'
	String get custom => '自定义';

	/// zh: '保存'
	String get save => '保存';

	/// zh: '媒体'
	String get media => '媒体';

	/// zh: '音频'
	String get audio => '音频';

	/// zh: '视频'
	String get video => '视频';

	/// zh: '分类'
	String get category => '分类';

	/// zh: '名称'
	String get name => '名称';

	/// zh: '删除'
	String get delete => '删除';

	/// zh: '加载失败'
	String get loadFailed => '加载失败';

	/// zh: '无标题'
	String get untitled => '无标题';

	/// zh: '重试'
	String get retry => '重试';

	/// zh: '{count} 个分类'
	String categoryCount({required Object count}) => '${count} 个分类';

	/// zh: '文件名'
	String get fileName => '文件名';

	/// zh: '关闭'
	String get close => '关闭';

	/// zh: 'DailyNotes'
	String get appName => 'DailyNotes';

	/// zh: '已配置'
	String get configured => '已配置';

	/// zh: '未配置'
	String get notConfigured => '未配置';

	/// zh: '已复制到剪贴板'
	String get copied => '已复制到剪贴板';

	/// zh: '学习'
	String get legacySceneStudy => '学习';

	/// zh: '工作'
	String get legacySceneWork => '工作';

	/// zh: '旅行'
	String get legacySceneTravel => '旅行';

	/// zh: '运动'
	String get legacySceneSports => '运动';

	/// zh: '好吃'
	String get legacySceneFood => '好吃';

	/// zh: '摸鱼'
	String get legacySceneSlacking => '摸鱼';

	/// zh: '糟糕'
	String get moodAwful => '糟糕';

	/// zh: '不好'
	String get moodBad => '不好';

	/// zh: '一般'
	String get moodOkay => '一般';

	/// zh: '不错'
	String get moodGood => '不错';

	/// zh: '很棒'
	String get moodGreat => '很棒';

	/// zh: '未记录'
	String get moodUnset => '未记录';
}

// Path: dailynotes
class Translations$dailynotes$zh {
	Translations$dailynotes$zh.internal(this._root);

	final Translations _root; // ignore: unused_field

	// Translations

	/// zh: '对话历史'
	String get assistantHistory => '对话历史';

	/// zh: '知识检索'
	String get assistantKnowledgeSearch => '知识检索';

	/// zh: '知识整理'
	String get assistantKnowledgeOrganize => '知识整理';

	/// zh: '输入关键词，查找本机笔记、知识主题和主题关联的笔记'
	String get assistantKnowledgeSearchHint => '输入关键词，查找本机笔记、知识主题和主题关联的笔记';

	/// zh: '关联主题 · {topics}'
	String assistantKnowledgeLinkedVia({required Object topics}) => '关联主题 · ${topics}';

	/// zh: '本地摘录'
	String get assistantKnowledgeExcerpts => '本地摘录';

	/// zh: '没有匹配的笔记或主题'
	String get assistantKnowledgeNoMatches => '没有匹配的笔记或主题';

	/// zh: '历史已完成'
	String get todoHistory => '历史已完成';

	/// zh: '完成日期未知'
	String get todoHistoryUnknownDate => '完成日期未知';

	/// zh: '暂无已完成任务'
	String get todoHistoryEmpty => '暂无已完成任务';

	/// zh: '搜索已完成任务'
	String get todoHistorySearch => '搜索已完成任务';

	/// zh: '清除搜索'
	String get todoHistoryClearSearch => '清除搜索';

	/// zh: '全部月份'
	String get todoHistoryAllMonths => '全部月份';

	/// zh: '全部'
	String get todoHistoryAllTypes => '全部';

	/// zh: '普通任务'
	String get todoHistoryOrdinary => '普通任务';

	/// zh: '查看完成时的记录'
	String get todoCompletionSnapshot => '查看完成时的记录';

	/// zh: '只显示完成时能确认为普通任务的记录。类型不明的记录可在「全部」中查看。'
	String get todoHistoryOrdinaryHint => '只显示完成时能确认为普通任务的记录。类型不明的记录可在「全部」中查看。';

	/// zh: '固定日历重复'
	String get todoHistoryFixedCalendar => '固定日历重复';

	/// zh: '包含固定每周任务。要单独查看这些任务，请选「固定每周」。'
	String get todoHistoryFixedCalendarHint => '包含固定每周任务。要单独查看这些任务，请选「固定每周」。';

	/// zh: '固定每周'
	String get todoHistoryWeekly => '固定每周';

	/// zh: '完成后间隔重复'
	String get todoHistoryInterval => '完成后间隔重复';

	/// zh: '没有匹配的已完成任务'
	String get todoHistoryNoMatches => '没有匹配的已完成任务';

	/// zh: '显示布局'
	String get diaryDateLayout => '显示布局';

	/// zh: '排序方式'
	String get diaryOrderGroup => '排序方式';

	/// zh: '日期分组连续时间流'
	String get diaryDateContinuous => '日期分组连续时间流';

	/// zh: '左侧日期轨'
	String get diaryDateRail => '左侧日期轨';

	/// zh: '月份层级时间流'
	String get diaryDateMonth => '月份层级时间流';

	/// zh: '首页'
	String get diaryHomeTab => '首页';

	/// zh: '长期记录'
	String get diaryLongRecords => '长期记录';

	/// zh: '暂无长期记录'
	String get diaryLongRecordsEmpty => '暂无长期记录';

	/// zh: '无法读取长期记录'
	String get diaryLongRecordsLoadFailed => '无法读取长期记录';

	/// zh: '阅读'
	String get diaryLongRecordRead => '阅读';

	/// zh: '创建时间'
	String get diaryLongRecordSortCreation => '创建时间';

	/// zh: '最近正式追加时间'
	String get diaryLongRecordSortRecentAppend => '最近正式追加时间';

	/// zh: '标题名称'
	String get diaryLongRecordSortTitle => '标题名称';

	/// zh: '笔记'
	String get notesTitle => '笔记';

	/// zh: '普通笔记'
	String get ordinaryNotes => '普通笔记';

	/// zh: '知识库'
	String get knowledgeBase => '知识库';

	/// zh: '常用文件夹'
	String get frequentFolders => '常用文件夹';

	/// zh: '查看全部'
	String get allFolders => '查看全部';

	/// zh: '文件夹目录'
	String get folderTree => '文件夹目录';

	/// zh: '最近笔记'
	String get recentNotes => '最近笔记';

	/// zh: '全部笔记'
	String get allNotes => '全部笔记';

	/// zh: '未分类'
	String get uncategorized => '未分类';

	/// zh: '新建文件夹'
	String get newFolder => '新建文件夹';

	/// zh: '文件夹名称'
	String get folderName => '文件夹名称';

	/// zh: '新建笔记'
	String get newNote => '新建笔记';

	/// zh: '标题（可选）'
	String get noteTitle => '标题（可选）';

	/// zh: '从这里开始记录……'
	String get noteBodyHint => '从这里开始记录……';

	/// zh: '分类与标签'
	String get diaryClassification => '分类与标签';

	/// zh: '主分类'
	String get diaryPrimaryCategory => '主分类';

	/// zh: '如需更改，请返回日记并解锁编辑。'
	String get diaryClassificationLocked => '如需更改，请返回日记并解锁编辑。';

	/// zh: '暂无标签'
	String get diaryClassificationNoTags => '暂无标签';

	/// zh: '未保存。日记已变更或所选分类已不可用，请重新核对。'
	String get diaryClassificationStale => '未保存。日记已变更或所选分类已不可用，请重新核对。';

	/// zh: '移除标签“{tag}”'
	String diaryClassificationRemoveTag({required Object tag}) => '移除标签“${tag}”';

	/// zh: '该名称由系统保留，请换一个标签名。'
	String get diaryClassificationReserved => '该名称由系统保留，请换一个标签名。';

	/// zh: '已有这个标签。'
	String get diaryClassificationDuplicate => '已有这个标签。';

	/// zh: '标签'
	String get noteTags => '标签';

	/// zh: '用逗号分隔多个标签'
	String get tagsHint => '用逗号分隔多个标签';

	/// zh: '还没有笔记'
	String get noNotes => '还没有笔记';

	/// zh: '点击底栏按钮，开始记录想法。'
	String get noNotesHint => '点击底栏按钮，开始记录想法。';

	/// zh: '还没有文件夹'
	String get noFolders => '还没有文件夹';

	/// zh: '创建文件夹来整理笔记。'
	String get noFoldersHint => '创建文件夹来整理笔记。';

	/// zh: '新建主题'
	String get newTopic => '新建主题';

	/// zh: '新建子主题'
	String get newSubtopic => '新建子主题';

	/// zh: '主题路径'
	String get topicPath => '主题路径';

	/// zh: '当前主题已不可用，请返回知识库。'
	String get topicPathUnavailable => '当前主题已不可用，请返回知识库。';

	/// zh: '主题名称'
	String get topicName => '主题名称';

	/// zh: '还没有知识主题'
	String get noTopics => '还没有知识主题';

	/// zh: '点击底栏按钮创建主题，再关联已有笔记。'
	String get noTopicsHint => '点击底栏按钮创建主题，再关联已有笔记。';

	/// zh: '子主题'
	String get subtopics => '子主题';

	/// zh: '关联笔记'
	String get linkedNotes => '关联笔记';

	/// zh: '关联主题'
	String get linkTopics => '关联主题';

	/// zh: '关联已有笔记'
	String get linkNotes => '关联已有笔记';

	/// zh: '还没有关联笔记'
	String get noLinkedNotes => '还没有关联笔记';

	/// zh: '关联原始笔记，在不同主题中阅读同一份内容。'
	String get linkNotesHint => '关联原始笔记，在不同主题中阅读同一份内容。';

	/// zh: '取消关联'
	String get unlink => '取消关联';

	/// zh: '确认取消这篇笔记与当前主题的关联？原始笔记会保留。'
	String get unlinkConfirm => '确认取消这篇笔记与当前主题的关联？原始笔记会保留。';

	/// zh: '查看失败详情'
	String get topicUnlinkFailureDetails => '查看失败详情';

	/// zh: '未能核验当前关联状态。'
	String get topicUnlinkReadFailed => '未能核验当前关联状态。';

	/// zh: '该关联已不可用，未尝试解除。'
	String get topicUnlinkLinkUnavailable => '该关联已不可用，未尝试解除。';

	/// zh: '本机关联写入失败，未确认解除。'
	String get topicUnlinkWriteFailed => '本机关联写入失败，未确认解除。';

	/// zh: '已检查：该笔记仍与当前主题关联。'
	String get topicUnlinkStillLinked => '已检查：该笔记仍与当前主题关联。';

	/// zh: '选择文件夹'
	String get chooseFolder => '选择文件夹';

	/// zh: '已移动 {moved} 篇，失败 {failed} 篇'
	String batchMoveResult({required Object moved, required Object failed}) => '已移动 ${moved} 篇，失败 ${failed} 篇';

	/// zh: '查看重试记录'
	String get linkAttemptHistory => '查看重试记录';

	/// zh: '核对失败项'
	String get reviewFailedLinks => '核对失败项';

	/// zh: '该批次缺少完整的版本记录，仅供查看。'
	String get linkHistoryReadOnly => '该批次缺少完整的版本记录，仅供查看。';

	/// zh: '原笔记暂不可用'
	String get linkNoteUnavailable => '原笔记暂不可用';

	/// zh: '关联失败'
	String get linkAttemptFailed => '关联失败';

	/// zh: '状态有变，已跳过'
	String get linkAttemptSkipped => '状态有变，已跳过';

	/// zh: '仅为选中的 {count} 篇笔记添加关联。原文和其他主题的关联保持不变。'
	String linkRetryImpact({required Object count}) => '仅为选中的 ${count} 篇笔记添加关联。原文和其他主题的关联保持不变。';

	/// zh: '已关联 {linked} 篇，失败 {failed} 篇'
	String batchLinkResult({required Object linked, required Object failed}) => '已关联 ${linked} 篇，失败 ${failed} 篇';

	/// zh: '查看失败详情'
	String get batchMoveFailureDetails => '查看失败详情';

	/// zh: '这篇笔记已变更或不可用。'
	String get batchMoveNoteChanged => '这篇笔记已变更或不可用。';

	/// zh: '目标文件夹或所在路径已变化。'
	String get batchMoveDestinationChanged => '目标文件夹或所在路径已变化。';

	/// zh: '这篇笔记未能移动。'
	String get batchMoveWriteFailed => '这篇笔记未能移动。';

	/// zh: '重试所选'
	String get batchMoveRetrySelected => '重试所选';

	/// zh: '查看冲突（{count}）'
	String batchMoveShowConflicts({required Object count}) => '查看冲突（${count}）';

	/// zh: '冲突清单'
	String get batchMoveConflicts => '冲突清单';

	/// zh: '冲突详情'
	String get batchMoveDetails => '冲突详情';

	/// zh: '选择时的文件夹'
	String get batchMoveSource => '选择时的文件夹';

	/// zh: '原定目标文件夹'
	String get batchMoveTarget => '原定目标文件夹';

	/// zh: '核对当前位置'
	String get batchMoveCheckLocation => '核对当前位置';

	/// zh: '本次查询到的位置'
	String get batchMoveCurrentLocation => '本次查询到的位置';

	/// zh: '暂时无法确认当前位置。'
	String get batchMoveLocationUnknown => '暂时无法确认当前位置。';

	/// zh: '状态有冲突，请重新检查后再移动。'
	String get batchMoveConflictReview => '状态有冲突，请重新检查后再移动。';

	/// zh: '移动笔记'
	String get moveNote => '移动笔记';

	/// zh: '确认将笔记移动到所选文件夹？正文和其他主题关联会保留。'
	String get moveConfirm => '确认将笔记移动到所选文件夹？正文和其他主题关联会保留。';

	/// zh: '管理'
	String get manage => '管理';

	/// zh: '重命名'
	String get rename => '重命名';

	/// zh: '确认'
	String get confirm => '确认';

	/// zh: '没有匹配的笔记'
	String get noMatches => '没有匹配的笔记';

	/// zh: '搜索笔记'
	String get searchNotes => '搜索笔记';

	/// zh: '关闭搜索'
	String get closeNotesSearch => '关闭搜索';

	/// zh: '无标题笔记'
	String get untitledNote => '无标题笔记';

	/// zh: '尚未保存'
	String get unsaved => '尚未保存';

	/// zh: '正在保存…'
	String get saving => '正在保存…';

	/// zh: '本机已保存'
	String get savedLocally => '本机已保存';

	/// zh: '保存失败，请重试'
	String get saveFailed => '保存失败，请重试';

	/// zh: '只读查阅其他笔记'
	String get browseNoteReferences => '只读查阅其他笔记';

	/// zh: '只读查阅'
	String get noteReferencesTitle => '只读查阅';

	/// zh: '原稿尚未保存，仍留在编辑器中。这里只显示其他笔记的本机文本。'
	String get noteReferencesHint => '原稿尚未保存，仍留在编辑器中。这里只显示其他笔记的本机文本。';

	/// zh: '暂无其他可查阅的笔记。'
	String get noteReferencesEmpty => '暂无其他可查阅的笔记。';

	/// zh: '这篇笔记已不在普通笔记列表中。'
	String get noteReferenceUnavailable => '这篇笔记已不在普通笔记列表中。';

	/// zh: '返回原稿'
	String get returnToNoteDraft => '返回原稿';

	/// zh: '只读查阅其他日记'
	String get browseDiaryReferences => '只读查阅其他日记';

	/// zh: '只读查阅日记'
	String get diaryReferencesTitle => '只读查阅日记';

	/// zh: '原稿仍在编辑器中，最新修改尚未确认保存。这里只显示本机其他未归档普通日记的文字。'
	String get diaryReferencesHint => '原稿仍在编辑器中，最新修改尚未确认保存。这里只显示本机其他未归档普通日记的文字。';

	/// zh: '搜索日记标题或正文'
	String get diaryReferenceSearch => '搜索日记标题或正文';

	/// zh: '暂无其他可查阅的日记。'
	String get diaryReferencesEmpty => '暂无其他可查阅的日记。';

	/// zh: '这篇日记已不在普通日记列表中。'
	String get diaryReferenceUnavailable => '这篇日记已不在普通日记列表中。';

	/// zh: '暂时无法读取本机日记，可重试或返回原稿。'
	String get diaryReferenceReadFailed => '暂时无法读取本机日记，可重试或返回原稿。';

	/// zh: '这篇新日记还没有写入本机。输入标题或正文后会自动保存。'
	String get diarySaveEmptyHint => '这篇新日记还没有写入本机。输入标题或正文后会自动保存。';

	/// zh: '最新修改还在编辑器中，稍后会自动写入本机。'
	String get diarySaveQueuedHint => '最新修改还在编辑器中，稍后会自动写入本机。';

	/// zh: '正在写入或核对本机记录，最新修改尚未确认。'
	String get diarySaveWritingHint => '正在写入或核对本机记录，最新修改尚未确认。';

	/// zh: '当前标题和正文已在本机确认保存。'
	String get diarySaveConfirmedHint => '当前标题和正文已在本机确认保存。';

	/// zh: '最新修改仍在编辑器中。请返回重试或导出，关闭应用可能丢失修改。'
	String get diarySaveFailedHint => '最新修改仍在编辑器中。请返回重试或导出，关闭应用可能丢失修改。';

	/// zh: '本机保存结果未确认'
	String get diarySaveUnconfirmed => '本机保存结果未确认';

	/// zh: '未能从本机核实这次保存。请保留当前页面，返回后可重试核对或导出内容。'
	String get diarySaveUnconfirmedHint => '未能从本机核实这次保存。请保留当前页面，返回后可重试核对或导出内容。';

	/// zh: '上次确认的本机版本修改于 {time}'
	String diarySaveModified({required Object time}) => '上次确认的本机版本修改于 ${time}';

	/// zh: '这里只显示本机日记状态，WebDAV 同步需另行手动操作。'
	String get diarySaveScope => '这里只显示本机日记状态，WebDAV 同步需另行手动操作。';

	/// zh: '笔记已在其他位置修改，当前内容未保存。请先复制或导出，再关闭并重新打开。'
	String get noteRevisionConflict => '笔记已在其他位置修改，当前内容未保存。请先复制或导出，再关闭并重新打开。';

	/// zh: '笔记已在其他位置修改，删除已取消。请重新打开并核对。'
	String get noteDeleteConflict => '笔记已在其他位置修改，删除已取消。请重新打开并核对。';

	/// zh: '笔记已移至回收站，删除期间的修改尚未保存。请先复制或导出当前内容。'
	String get noteDeletedWithDraft => '笔记已移至回收站，删除期间的修改尚未保存。请先复制或导出当前内容。';

	/// zh: '目标文件夹路径已变化，当前内容未保存。请重新选择目标或复制内容。'
	String get noteMoveSaveConflict => '目标文件夹路径已变化，当前内容未保存。请重新选择目标或复制内容。';

	/// zh: '本机保存，尚未同步'
	String get localOnly => '本机保存，尚未同步';

	/// zh: '内容尚未保存'
	String get unsavedExitTitle => '内容尚未保存';

	/// zh: '本机保存尚未成功。可以重试或复制内容，请保留当前页面以避免丢失。'
	String get unsavedExitHint => '本机保存尚未成功。可以重试或复制内容，请保留当前页面以避免丢失。';

	/// zh: '继续编辑'
	String get keepEditing => '继续编辑';

	/// zh: '复制内容'
	String get copyContent => '复制内容';

	/// zh: '重试'
	String get retry => '重试';

	/// zh: '已复制到剪贴板'
	String get copied => '已复制到剪贴板';

	/// zh: '请填写名称'
	String get emptyName => '请填写名称';

	/// zh: '删除这篇笔记？'
	String get deleteNote => '删除这篇笔记？';

	/// zh: '笔记将移入回收站，原有主题关联暂不展示。'
	String get deleteNoteHint => '笔记将移入回收站，原有主题关联暂不展示。';

	/// zh: '删除主题'
	String get deleteTopic => '删除主题';

	/// zh: '仅删除当前主题'
	String get deleteTopicOnly => '仅删除当前主题';

	/// zh: '删除整棵主题树'
	String get deleteTopicTree => '删除整棵主题树';

	/// zh: '仅删除当前主题会提升其子主题；删除整棵主题树会一并移入回收站。原始笔记均会保留。'
	String get deleteTopicHint => '仅删除当前主题会提升其子主题；删除整棵主题树会一并移入回收站。原始笔记均会保留。';

	/// zh: '已存在相同名称'
	String get nameAlreadyExists => '已存在相同名称';

	/// zh: '篇笔记'
	String get notesCount => '篇笔记';

	/// zh: '选择要关联的笔记'
	String get selectNotes => '选择要关联的笔记';

	/// zh: '已关联'
	String get linked => '已关联';

	/// zh: '已选择'
	String get selected => '已选择';

	/// zh: '没有可关联的笔记，请先创建笔记。'
	String get noneAvailable => '没有可关联的笔记，请先创建笔记。';

	/// zh: '文件夹'
	String get folder => '文件夹';

	/// zh: '一级主题'
	String get rootTopics => '一级主题';

	/// zh: '待办'
	String get todosTitle => '待办';

	/// zh: '当天待办'
	String get todayTodos => '当天待办';

	/// zh: '分组待办'
	String get groupedTodos => '分组待办';

	/// zh: '逾期'
	String get overdue => '逾期';

	/// zh: '今天'
	String get today => '今天';

	/// zh: '未来七天'
	String get nextSevenDays => '未来七天';

	/// zh: '以后'
	String get later => '以后';

	/// zh: '无日期'
	String get noDate => '无日期';

	/// zh: '已完成'
	String get completed => '已完成';

	/// zh: '还没有待办'
	String get noTodos => '还没有待办';

	/// zh: '点击底栏按钮，记下下一件事'
	String get noTodosHint => '点击底栏按钮，记下下一件事';

	/// zh: '新建待办'
	String get newTodo => '新建待办';

	/// zh: '编辑待办'
	String get editTodo => '编辑待办';

	/// zh: '任务内容'
	String get todoTitle => '任务内容';

	/// zh: '备注'
	String get todoDetails => '备注';

	/// zh: '计划日期'
	String get dueDate => '计划日期';

	/// zh: '选择日期'
	String get chooseDate => '选择日期';

	/// zh: '清除日期'
	String get clearDate => '清除日期';

	/// zh: '保存'
	String get save => '保存';

	/// zh: '取消'
	String get cancel => '取消';

	/// zh: '请填写任务内容'
	String get titleRequired => '请填写任务内容';

	/// zh: '提醒默认关闭'
	String get notificationsOff => '提醒默认关闭';

	/// zh: '标记完成'
	String get markComplete => '标记完成';

	/// zh: '标记未完成'
	String get markIncomplete => '标记未完成';

	/// zh: '删除'
	String get delete => '删除';

	/// zh: '确认删除这项待办？'
	String get deleteTodo => '确认删除这项待办？';

	/// zh: '待办将移入回收站。'
	String get deleteTodoHint => '待办将移入回收站。';

	/// zh: '删除失败，待办未删除。'
	String get deleteTodoFailed => '删除失败，待办未删除。';

	/// zh: '新建待办'
	String get addTask => '新建待办';

	/// zh: '新建'
	String get create => '新建';

	/// zh: '本机数据加载失败，请重试'
	String get storeOpenFailed => '本机数据加载失败，请重试';

	/// zh: '未保存的更改'
	String get unsavedChanges => '未保存的更改';

	/// zh: '放弃更改'
	String get discardChanges => '放弃更改';

	/// zh: '返回会丢弃尚未保存的待办内容。'
	String get unsavedChangesHint => '返回会丢弃尚未保存的待办内容。';

	/// zh: '默认清单'
	String get defaultTaskList => '默认清单';

	/// zh: '富文本编辑器体验'
	String get editorPreview => '富文本编辑器体验';

	/// zh: '此体验页面不保存内容，返回后内容会清除。'
	String get editorPreviewNotice => '此体验页面不保存内容，返回后内容会清除。';

	/// zh: '表格示例'
	String get simpleTablePreview => '表格示例';

	/// zh: '这是静态示例，可在体验页的「+」中插入表格；体验内容不会保存。'
	String get simpleTablePreviewNotice => '这是静态示例，可在体验页的「+」中插入表格；体验内容不会保存。';

	/// zh: '表格（体验）'
	String get editorSimpleTablePreview => '表格（体验）';

	/// zh: '提示块'
	String get editorCallout => '提示块';

	/// zh: '代码块'
	String get editorCodeBlock => '代码块';

	/// zh: '代码语言'
	String get editorCodeLanguage => '代码语言';

	/// zh: '纯文本'
	String get editorCodePlainText => '纯文本';

	/// zh: '搜索代码语言'
	String get editorCodeSearch => '搜索代码语言';

	/// zh: '清除搜索'
	String get editorCodeClearSearch => '清除搜索';

	/// zh: '没有匹配的语言'
	String get editorCodeNoMatches => '没有匹配的语言';

	/// zh: '代码块已变化，未更改语言。请重新打开选择。'
	String get editorCodeChanged => '代码块已变化，未更改语言。请重新打开选择。';

	/// zh: '数学公式'
	String get editorEquation => '数学公式';

	/// zh: '编辑公式'
	String get editorEquationEdit => '编辑公式';

	/// zh: 'LaTeX 源码'
	String get editorEquationSource => 'LaTeX 源码';

	/// zh: '预览'
	String get editorEquationPreview => '预览';

	/// zh: '请输入公式，无需在两端加美元符号。'
	String get editorEquationEmpty => '请输入公式，无需在两端加美元符号。';

	/// zh: '无法显示此公式，请检查 LaTeX 语法和括号是否配对。'
	String get editorEquationInvalid => '无法显示此公式，请检查 LaTeX 语法和括号是否配对。';

	/// zh: '公式过长或过于复杂，请缩短公式或简化写法。'
	String get editorEquationLimit => '公式过长或过于复杂，请缩短公式或简化写法。';

	/// zh: '笔记已变化，请先复制公式再返回笔记。'
	String get editorEquationChanged => '笔记已变化，请先复制公式再返回笔记。';

	/// zh: '笔记将超出文档大小限制，请缩短公式或取消返回。'
	String get editorEquationLarge => '笔记将超出文档大小限制，请缩短公式或取消返回。';

	/// zh: '请单独编辑此区块，暂不支持跨代码块、提示块或公式合并编辑。'
	String get editorTextLeafGuard => '请单独编辑此区块，暂不支持跨代码块、提示块或公式合并编辑。';

	/// zh: '添加表格行'
	String get editorAddTableRow => '添加表格行';

	/// zh: '添加表格列'
	String get editorAddTableColumn => '添加表格列';

	/// zh: '当前行操作'
	String get editorTableRowActions => '当前行操作';

	/// zh: '当前列操作'
	String get editorTableColumnActions => '当前列操作';

	/// zh: '在上方插入行'
	String get editorTableInsertAbove => '在上方插入行';

	/// zh: '在下方插入行'
	String get editorTableInsertBelow => '在下方插入行';

	/// zh: '在左侧插入列'
	String get editorTableInsertLeft => '在左侧插入列';

	/// zh: '在右侧插入列'
	String get editorTableInsertRight => '在右侧插入列';

	/// zh: '在表格末尾添加行'
	String get editorTableAppendRow => '在表格末尾添加行';

	/// zh: '在表格末尾添加列'
	String get editorTableAppendColumn => '在表格末尾添加列';

	/// zh: '删除当前行'
	String get editorTableDeleteRow => '删除当前行';

	/// zh: '删除当前列'
	String get editorTableDeleteColumn => '删除当前列';

	/// zh: '删除整张表格'
	String get editorTableDeleteTable => '删除整张表格';

	/// zh: '删除整张表格？'
	String get editorTableDeleteConfirmTitle => '删除整张表格？';

	/// zh: '将删除整张表格以及其中的行、列、单元格内容和附件引用。可通过撤销恢复。'
	String get editorTableDeleteConfirmMessage => '将删除整张表格以及其中的行、列、单元格内容和附件引用。可通过撤销恢复。';

	/// zh: '复制并插入当前行'
	String get editorTableDuplicateRow => '复制并插入当前行';

	/// zh: '复制并插入当前列'
	String get editorTableDuplicateColumn => '复制并插入当前列';

	/// zh: '复制当前行纯文本'
	String get editorTableCopyRowText => '复制当前行纯文本';

	/// zh: '复制当前列纯文本'
	String get editorTableCopyColumnText => '复制当前列纯文本';

	/// zh: '清空当前行内容'
	String get editorTableClearRow => '清空当前行内容';

	/// zh: '清空当前列内容'
	String get editorTableClearColumn => '清空当前列内容';

	/// zh: '表头行'
	String get editorTableHeaderRow => '表头行';

	/// zh: '表头列'
	String get editorTableHeaderColumn => '表头列';

	/// zh: '表格至少需要保留一行和一列。'
	String get editorTablePreviewMinimum => '表格至少需要保留一行和一列。';

	/// zh: '请在单个单元格内编辑。暂不支持换行、跨格操作或在单元格边界删除。'
	String get editorTablePreviewGuard => '请在单个单元格内编辑。暂不支持换行、跨格操作或在单元格边界删除。';

	/// zh: '请结束输入并将光标放在表格单元格中，再尝试行列操作。'
	String get editorTablePreviewActionUnavailable => '请结束输入并将光标放在表格单元格中，再尝试行列操作。';

	/// zh: '操作会超出文档大小限制，表格未更改。'
	String get editorTablePreviewTooLarge => '操作会超出文档大小限制，表格未更改。';

	/// zh: '表格包含暂不支持此操作的复杂内容。'
	String get editorTablePreviewUnsupportedCopy => '表格包含暂不支持此操作的复杂内容。';

	/// zh: '行列操作结果暂时无法确认，请先检查表格。'
	String get editorTablePreviewResultUncertain => '行列操作结果暂时无法确认，请先检查表格。';

	/// zh: '放弃未保存内容'
	String get discardUnsavedAction => '放弃未保存内容';

	/// zh: '确认丢失未保存内容？'
	String get discardUnsavedTitle => '确认丢失未保存内容？';

	/// zh: '最新修改尚未保存。离开后这些修改将丢失，无法恢复。'
	String get discardUnsavedWarning => '最新修改尚未保存。离开后这些修改将丢失，无法恢复。';

	/// zh: '确认放弃并离开'
	String get discardUnsavedConfirm => '确认放弃并离开';

	/// zh: '查看并复制当前文字'
	String get emergencyTextPreview => '查看并复制当前文字';

	/// zh: '仅含打开预览时的标题与正文文字，不含附件和完整排版。复制会将明文放入系统剪贴板，编辑内容仍需保存。'
	String get emergencyTextScope => '仅含打开预览时的标题与正文文字，不含附件和完整排版。复制会将明文放入系统剪贴板，编辑内容仍需保存。';

	/// zh: '无法确认当前编辑内容，请返回编辑器核对或重新读取。'
	String get emergencyTextUnavailable => '无法确认当前编辑内容，请返回编辑器核对或重新读取。';

	/// zh: '当前没有可复制的文字。'
	String get emergencyTextEmpty => '当前没有可复制的文字。';

	/// zh: '复制全部文字'
	String get emergencyTextCopy => '复制全部文字';

	/// zh: '编辑内容已变化，尚未复制。请重新读取。'
	String get emergencyTextChanged => '编辑内容已变化，尚未复制。请重新读取。';

	/// zh: '应急导出 ZIP'
	String get emergencyExport => '应急导出 ZIP';

	/// zh: '仅包含当前笔记文字，不含附件或其他记录。密码遗失后无法恢复；ZIP 文件名可能可见。'
	String get emergencyExportWarning => '仅包含当前笔记文字，不含附件或其他记录。密码遗失后无法恢复；ZIP 文件名可能可见。';

	/// zh: '设置密码'
	String get emergencyPassword => '设置密码';

	/// zh: '再次输入密码'
	String get emergencyPasswordConfirm => '再次输入密码';

	/// zh: '密码不能为空且两次必须一致'
	String get emergencyPasswordMismatch => '密码不能为空且两次必须一致';

	/// zh: '已导出部分内容：仅当前笔记文字，不含附件'
	String get emergencyExportPartial => '已导出部分内容：仅当前笔记文字，不含附件';

	/// zh: '应急导出失败，请重试或复制内容'
	String get emergencyExportFailed => '应急导出失败，请重试或复制内容';

	/// zh: '已取消导出，编辑内容仍保留'
	String get emergencyExportCancelled => '已取消导出，编辑内容仍保留';

	/// zh: '导出期间内容发生变化，尚未保存应急包。请重新导出最新内容。'
	String get emergencyExportChanged => '导出期间内容发生变化，尚未保存应急包。请重新导出最新内容。';

	/// zh: '应急包已保存，但内容在导出期间发生变化。请重新导出最新内容。'
	String get emergencyExportOlderVersion => '应急包已保存，但内容在导出期间发生变化。请重新导出最新内容。';

	/// zh: '应急包已保存，但无法确认它是否包含最新内容。请返回编辑页核对并重新导出。'
	String get emergencyExportSavedUnverified => '应急包已保存，但无法确认它是否包含最新内容。请返回编辑页核对并重新导出。';

	/// zh: '未能确认应急包是否保存，请检查目标位置或重试；编辑内容仍保留。'
	String get emergencyExportUnconfirmed => '未能确认应急包是否保存，请检查目标位置或重试；编辑内容仍保留。';

	/// zh: '锁定编辑'
	String get lockEditing => '锁定编辑';

	/// zh: '解锁编辑'
	String get unlockEditing => '解锁编辑';

	/// zh: '文档格式暂不支持或内容损坏，已保留原文，请勿覆盖。'
	String get richDocumentUnsupported => '文档格式暂不支持或内容损坏，已保留原文，请勿覆盖。';

	/// zh: '以下仅预览部分可识别的小型纯文本表格，其他正文、格式和附件可能未显示；此处不能编辑。原始内容未更改。'
	String get recoveryTablePreviewNotice => '以下仅预览部分可识别的小型纯文本表格，其他正文、格式和附件可能未显示；此处不能编辑。原始内容未更改。';

	/// zh: '复制文档 JSON'
	String get copyRichJson => '复制文档 JSON';

	/// zh: '仅包含当前富文本文档和文字，不含附件或其他记录。密码遗失后无法恢复；ZIP 文件名可能可见。'
	String get richEmergencyExportWarning => '仅包含当前富文本文档和文字，不含附件或其他记录。密码遗失后无法恢复；ZIP 文件名可能可见。';

	/// zh: '已导出部分内容：当前文档和文字，不含附件'
	String get richEmergencyExportPartial => '已导出部分内容：当前文档和文字，不含附件';

	/// zh: '复制原始文档 JSON'
	String get copyOriginalJson => '复制原始文档 JSON';

	/// zh: '等待保存…'
	String get saveQueued => '等待保存…';

	/// zh: '当前笔记尚未接入 WebDAV 同步'
	String get noteSyncUnavailable => '当前笔记尚未接入 WebDAV 同步';

	/// zh: '搜索文件夹路径'
	String get searchFolders => '搜索文件夹路径';

	/// zh: '清除搜索'
	String get clearFolderSearch => '清除搜索';

	/// zh: '没有匹配的文件夹'
	String get noFolderMatches => '没有匹配的文件夹';

	/// zh: '管理自定义别名'
	String get folderAliases => '管理自定义别名';

	/// zh: '在文件夹搜索中输入完整别名即可找到此文件夹。别名仅保存在本机，未接入 WebDAV。'
	String get folderAliasesLocal => '在文件夹搜索中输入完整别名即可找到此文件夹。别名仅保存在本机，未接入 WebDAV。';

	/// zh: '此文件夹还没有自定义别名'
	String get folderAliasesEmpty => '此文件夹还没有自定义别名';

	/// zh: '添加别名'
	String get addFolderAlias => '添加别名';

	/// zh: '编辑别名'
	String get editFolderAlias => '编辑别名';

	/// zh: '移除别名'
	String get removeFolderAlias => '移除别名';

	/// zh: '只移除此文件夹的别名“{alias}”，保留文件夹和笔记。'
	String removeFolderAliasHint({required Object alias}) => '只移除此文件夹的别名“${alias}”，保留文件夹和笔记。';

	/// zh: '请输入 1 至 40 个字符，部分符号占两个字符。'
	String get folderAliasLength => '请输入 1 至 40 个字符，部分符号占两个字符。';

	/// zh: '此文件夹已有这个别名'
	String get folderAliasDuplicate => '此文件夹已有这个别名';

	/// zh: '别名或目录已变化，请返回重新选择。'
	String get folderAliasChanged => '别名或目录已变化，请返回重新选择。';

	/// zh: '文件夹更多操作'
	String get folderMore => '文件夹更多操作';

	/// zh: '当前文件夹'
	String get currentFolder => '当前文件夹';

	/// zh: '查看此文件夹的笔记'
	String get viewFolderNotes => '查看此文件夹的笔记';

	/// zh: '“{path}”的更多操作'
	String currentFolderMore({required Object path}) => '“${path}”的更多操作';

	/// zh: '重命名文件夹'
	String get renameFolder => '重命名文件夹';

	/// zh: '名称已调整为“{name}”，以避免同级重名。'
	String folderRenamedTo({required Object name}) => '名称已调整为“${name}”，以避免同级重名。';

	/// zh: '删除文件夹“{name}”？'
	String removeFolderTitle({required Object name}) => '删除文件夹“${name}”？';

	/// zh: '将 {notes} 篇笔记及 {trashed} 篇回收站笔记转移到“{destination}”，并将 {folders} 个直属子文件夹提升到上一级。笔记正文和子文件夹内容会保留；同名文件夹会自动更名。'
	String removeFolderImpact({required Object notes, required Object trashed, required Object destination, required Object folders}) => '将 ${notes} 篇笔记及 ${trashed} 篇回收站笔记转移到“${destination}”，并将 ${folders} 个直属子文件夹提升到上一级。笔记正文和子文件夹内容会保留；同名文件夹会自动更名。';

	/// zh: '文件夹内容已变化，请重新查看影响范围后确认。'
	String get folderChangedRetry => '文件夹内容已变化，请重新查看影响范围后确认。';

	/// zh: '“{name}”的子文件夹已移至上一级'
	String promotedFolders({required Object name}) => '“${name}”的子文件夹已移至上一级';

	/// zh: '原名“{name}”'
	String promotedFolderOriginal({required Object name}) => '原名“${name}”';

	/// zh: '当前位置无法核实，暂时无法打开。'
	String get promotedFolderUnavailable => '当前位置无法核实，暂时无法打开。';

	/// zh: '本机版本历史'
	String get noteLocalHistory => '本机版本历史';

	/// zh: '从编辑页已保存的版本往前查看本机记录，编号可能不连续。未保存的修改不在其中。'
	String get noteVersionScope => '从编辑页已保存的版本往前查看本机记录，编号可能不连续。未保存的修改不在其中。';

	/// zh: '编辑页所载版本'
	String get noteVersionBase => '编辑页所载版本';

	/// zh: '点按可预览，勾选两个版本可对比。'
	String get noteVersionGuide => '点按可预览，勾选两个版本可对比。';

	/// zh: '没有可查的本机保存记录。'
	String get noteVersionEmpty => '没有可查的本机保存记录。';

	/// zh: '此版本无法核实，未显示内容。'
	String get noteVersionUnavailable => '此版本无法核实，未显示内容。';

	/// zh: '本机版本 {revision}'
	String noteVersionName({required Object revision}) => '本机版本 ${revision}';

	/// zh: '逐处查看正文差异'
	String get noteReviewChanges => '逐处查看正文差异';

	/// zh: '此版本没有对应行'
	String get noteMissingLines => '此版本没有对应行';

	/// zh: '空行'
	String get noteBlankLine => '空行';

	/// zh: '第 {number} 行'
	String noteLineNumber({required Object number}) => '第 ${number} 行';

	/// zh: '差异范围较大，合并展示首末差异之间的内容，可能包含未改动的行。'
	String get noteLargeDifference => '差异范围较大，合并展示首末差异之间的内容，可能包含未改动的行。';

	/// zh: '对比版本'
	String get noteVersionCompare => '对比版本';

	/// zh: '标题已更改'
	String get noteVersionFieldTitle => '标题已更改';

	/// zh: '正文文字已更改'
	String get noteVersionFieldBody => '正文文字已更改';

	/// zh: '文档数据不同，文字预览无法显示全部格式或区块变化。'
	String get noteVersionFieldDoc => '文档数据不同，文字预览无法显示全部格式或区块变化。';

	/// zh: '标签已更改'
	String get noteVersionFieldTags => '标签已更改';

	/// zh: '所属文件夹已更改'
	String get noteVersionFieldFolder => '所属文件夹已更改';

	/// zh: '标题、正文、标签和所属文件夹相同。'
	String get noteVersionSame => '标题、正文、标签和所属文件夹相同。';

	/// zh: '无正文文字'
	String get noteVersionNoText => '无正文文字';

	/// zh: '文档目录'
	String get documentOutline => '文档目录';

	/// zh: '书签'
	String get documentBookmarks => '书签';

	/// zh: '返回上次编辑位置'
	String get returnToLastEdit => '返回上次编辑位置';

	/// zh: '无法确认上次编辑位置，请在正文中重新选择。'
	String get lastEditUnavailable => '无法确认上次编辑位置，请在正文中重新选择。';

	/// zh: '添加书签'
	String get bookmarkAdd => '添加书签';

	/// zh: '书签名称'
	String get bookmarkName => '书签名称';

	/// zh: '新书签'
	String get bookmarkDefaultName => '新书签';

	/// zh: '请输入书签名称'
	String get bookmarkNameRequired => '请输入书签名称';

	/// zh: '还没有书签'
	String get bookmarkEmpty => '还没有书签';

	/// zh: '正文、目标或保存状态已变化，暂时无法定位此书签。'
	String get bookmarkUnavailable => '正文、目标或保存状态已变化，暂时无法定位此书签。';

	/// zh: '无法识别当前位置，请滚动到可见的正文段落后重试。'
	String get bookmarkPositionUnavailable => '无法识别当前位置，请滚动到可见的正文段落后重试。';

	/// zh: '请先保存当前记录；长期记录的新追加需先提交。'
	String get bookmarkSaveFirst => '请先保存当前记录；长期记录的新追加需先提交。';

	/// zh: '正文或保存状态已变化，未添加书签，请重新选择位置。'
	String get bookmarkChanged => '正文或保存状态已变化，未添加书签，请重新选择位置。';

	/// zh: '书签读取或保存结果未确认，请关闭后重新打开重试。'
	String get bookmarkStorageError => '书签读取或保存结果未确认，请关闭后重新打开重试。';

	/// zh: '撤销删除'
	String get bookmarkUndoDelete => '撤销删除';

	/// zh: '重新绑定到当前位置'
	String get bookmarkRebind => '重新绑定到当前位置';

	/// zh: '重新绑定书签'
	String get bookmarkRebindTitle => '重新绑定书签';

	/// zh: '将书签“{name}”重新绑定到当前阅读位置？原位置无法自动确认。'
	String bookmarkRebindConfirm({required Object name}) => '将书签“${name}”重新绑定到当前阅读位置？原位置无法自动确认。';

	/// zh: '搜索标题'
	String get searchOutline => '搜索标题';

	/// zh: '清除标题搜索'
	String get clearOutlineSearch => '清除标题搜索';

	/// zh: '返回上次阅读位置'
	String get outlinePreviousPosition => '返回上次阅读位置';

	/// zh: '上次阅读位置已变化或无法定位，请重新选择。'
	String get outlinePreviousUnavailable => '上次阅读位置已变化或无法定位，请重新选择。';

	/// zh: '文档中还没有标题'
	String get outlineEmpty => '文档中还没有标题';

	/// zh: '没有匹配的标题'
	String get outlineNoMatch => '没有匹配的标题';

	/// zh: '展开标题'
	String get outlineExpand => '展开标题';

	/// zh: '折叠标题'
	String get outlineCollapse => '折叠标题';

	/// zh: '无文字标题'
	String get untitledHeading => '无文字标题';

	/// zh: '当前标题已变化或暂时无法定位，请重新打开目录。'
	String get outlineUnavailable => '当前标题已变化或暂时无法定位，请重新打开目录。';

	/// zh: '进入下一级目录'
	String get enterFolderBranch => '进入下一级目录';

	/// zh: '搜索全部文件夹的笔记和标签'
	String get searchNotesEverywhere => '搜索全部文件夹的笔记和标签';

	/// zh: '搜索结果'
	String get noteSearchResults => '搜索结果';

	/// zh: '选区或正文已变化，请返回正文重新选择。'
	String get editorSelectionChanged => '选区或正文已变化，请返回正文重新选择。';

	/// zh: '复制失败，请重新选择后重试。'
	String get editorCopyFailed => '复制失败，请重新选择后重试。';

	/// zh: '剪切纯文本'
	String get editorCutPlainText => '剪切纯文本';

	/// zh: '粘贴纯文本'
	String get editorPastePlainText => '粘贴纯文本';

	/// zh: '剪贴板操作未完成，请结束输入并重新选择后重试。'
	String get editorClipboardUnavailable => '剪贴板操作未完成，请结束输入并重新选择后重试。';

	/// zh: '暂不支持剪切带格式的文字。'
	String get editorClipboardFormatting => '暂不支持剪切带格式的文字。';

	/// zh: '剪贴板中没有可用文字。'
	String get editorClipboardEmpty => '剪贴板中没有可用文字。';

	/// zh: '无法读写剪贴板，请重试。'
	String get editorClipboardFailed => '无法读写剪贴板，请重试。';

	/// zh: '暂不支持粘贴该内容或在当前位置粘贴多行文字。'
	String get editorClipboardUnsupportedText => '暂不支持粘贴该内容或在当前位置粘贴多行文字。';

	/// zh: '操作结果暂时无法确认，请检查体验内容。'
	String get editorClipboardUncertain => '操作结果暂时无法确认，请检查体验内容。';

	/// zh: '返回排版'
	String get editorBackToFormat => '返回排版';

	/// zh: '文字颜色'
	String get editorTextColor => '文字颜色';

	/// zh: '文字高亮'
	String get editorHighlightColor => '文字高亮';

	/// zh: '完成'
	String get editorFormatDone => '完成';

	/// zh: '展开更多格式'
	String get editorFormatExpand => '展开更多格式';

	/// zh: '收起更多格式'
	String get editorFormatCollapse => '收起更多格式';

	/// zh: '左对齐'
	String get editorAlignLeft => '左对齐';

	/// zh: '居中'
	String get editorAlignCenter => '居中';

	/// zh: '右对齐'
	String get editorAlignRight => '右对齐';

	/// zh: '默认颜色'
	String get editorColorDefault => '默认颜色';

	/// zh: '红色'
	String get editorColorRed => '红色';

	/// zh: '橙色'
	String get editorColorOrange => '橙色';

	/// zh: '黄色'
	String get editorColorYellow => '黄色';

	/// zh: '绿色'
	String get editorColorGreen => '绿色';

	/// zh: '蓝色'
	String get editorColorBlue => '蓝色';

	/// zh: '紫色'
	String get editorColorPurple => '紫色';

	/// zh: '一级标题'
	String get editorHeading1 => '一级标题';

	/// zh: '二级标题'
	String get editorHeading2 => '二级标题';

	/// zh: '三级标题'
	String get editorHeading3 => '三级标题';

	/// zh: '折叠列表'
	String get editorToggle => '折叠列表';

	/// zh: '折叠一级标题'
	String get editorToggleHeading1 => '折叠一级标题';

	/// zh: '折叠二级标题'
	String get editorToggleHeading2 => '折叠二级标题';

	/// zh: '折叠三级标题'
	String get editorToggleHeading3 => '折叠三级标题';

	/// zh: '添加内容'
	String get toggleAddContent => '添加内容';

	/// zh: '展开折叠内容'
	String get toggleExpand => '展开折叠内容';

	/// zh: '折叠内容'
	String get toggleCollapse => '折叠内容';

	/// zh: '请先将光标或选区移出折叠内容。'
	String get toggleSelectionInside => '请先将光标或选区移出折叠内容。';

	/// zh: '为保护折叠内容，请展开并分别编辑相关区块；如区块操作不可用，请重新打开文档。'
	String get toggleComplexSelection => '为保护折叠内容，请展开并分别编辑相关区块；如区块操作不可用，请重新打开文档。';

	/// zh: '显示折叠列表'
	String get outlineShowToggles => '显示折叠列表';

	/// zh: '字体'
	String get editorFont => '字体';

	/// zh: '默认字体'
	String get editorFontDefault => '默认字体';

	/// zh: '无衬线'
	String get editorFontSans => '无衬线';

	/// zh: '衬线'
	String get editorFontSerif => '衬线';

	/// zh: '等宽字体'
	String get editorFontMono => '等宽字体';

	/// zh: '部分字体无法加载，请检查字体文件。'
	String get editorFontLoadFailed => '部分字体无法加载，请检查字体文件。';

	/// zh: '链接地址'
	String get editorLinkAddress => '链接地址';

	/// zh: '选中文字的链接不一致。保存新地址会将它应用到整个选区。'
	String get editorLinkMixedHint => '选中文字的链接不一致。保存新地址会将它应用到整个选区。';

	/// zh: '链接将应用于选中的可见文字，原有文字和格式保持不变；折叠内容不会更改。'
	String get editorLinkMultipleBlocksHint => '链接将应用于选中的可见文字，原有文字和格式保持不变；折叠内容不会更改。';

	/// zh: '显示文字不能换行。'
	String get editorLinkTextInvalid => '显示文字不能换行。';

	/// zh: '请输入有效的网址、邮箱或电话号码链接。'
	String get editorLinkInvalid => '请输入有效的网址、邮箱或电话号码链接。';

	/// zh: '链接未应用，请重试。'
	String get editorLinkApplyFailed => '链接未应用，请重试。';

	/// zh: '移除链接'
	String get editorLinkRemove => '移除链接';

	/// zh: '文档操作'
	String get documentActions => '文档操作';

	/// zh: '归档'
	String get archiveNote => '归档';

	/// zh: '取消归档'
	String get unarchiveNote => '取消归档';

	/// zh: '已归档'
	String get archiveSucceeded => '已归档';

	/// zh: '已取消归档'
	String get unarchiveSucceeded => '已取消归档';

	/// zh: '归档失败，请重试'
	String get archiveFailed => '归档失败，请重试';

	/// zh: '取消归档失败，请重试'
	String get unarchiveFailed => '取消归档失败，请重试';

	/// zh: '相似文件夹'
	String get similarFolders => '相似文件夹';

	/// zh: '移动到“{target}”？正文和知识主题关联会保留。'
	String moveConfirmTarget({required Object target}) => '移动到“${target}”？正文和知识主题关联会保留。';

	/// zh: '目标文件夹或其路径已变化，请重新选择。'
	String get moveTargetChanged => '目标文件夹或其路径已变化，请重新选择。';

	/// zh: '无法核对目标文件夹，笔记尚未移动。'
	String get moveTargetCheckFailed => '无法核对目标文件夹，笔记尚未移动。';
}

// Path: dailynotesNavigation
class Translations$dailynotesNavigation$zh {
	Translations$dailynotesNavigation$zh.internal(this._root);

	final Translations _root; // ignore: unused_field

	// Translations

	/// zh: '核对当前关联'
	String get checkCurrentLinks => '核对当前关联';

	/// zh: '当前已关联，关联记录已变化。'
	String get linkCurrentlyChanged => '当前已关联，关联记录已变化。';

	/// zh: '当前未关联'
	String get linkCurrentlyAbsent => '当前未关联';

	/// zh: '本次绑定的电脑访问地址'
	String get lanAddressTitle => '本次绑定的电脑访问地址';

	/// zh: '工作台地址已更换，请停用旧地址。'
	String get lanAddressChanged => '工作台地址已更换，请停用旧地址。';

	/// zh: '请在同一可信私人 Wi-Fi 下，在电脑浏览器手动输入上方完整地址，按提示配对。'
	String get lanAddressManual => '请在同一可信私人 Wi-Fi 下，在电脑浏览器手动输入上方完整地址，按提示配对。';

	/// zh: '更换 Wi-Fi 或手机 IP 后，请先停止服务，再手动开启并核对地址。'
	String get lanAddressRestart => '更换 Wi-Fi 或手机 IP 后，请先停止服务，再手动开启并核对地址。';

	/// zh: '当前没有可用的绑定地址。请确认手机已连接可信私人 Wi-Fi，再手动开启服务。'
	String get lanAddressMissing => '当前没有可用的绑定地址。请确认手机已连接可信私人 Wi-Fi，再手动开启服务。';

	/// zh: '当前没有可用的绑定地址。请先停止服务，再检查私人 Wi-Fi 并手动开启。'
	String get lanAddressUnbound => '当前没有可用的绑定地址。请先停止服务，再检查私人 Wi-Fi 并手动开启。';

	/// zh: '未启动 · 仅在可信的私人 Wi-Fi 下开启'
	String get lanIdle => '未启动 · 仅在可信的私人 Wi-Fi 下开启';

	/// zh: '正在启动局域网服务…'
	String get lanStarting => '正在启动局域网服务…';

	/// zh: '运行中 · 已授权会话 {count} 个'
	String lanActive({required Object count}) => '运行中 · 已授权会话 ${count} 个';

	/// zh: '正在停止服务并断开电脑连接…'
	String get lanStopping => '正在停止服务并断开电脑连接…';

	/// zh: '局域网 Web 服务已停止'
	String get lanStopped => '局域网 Web 服务已停止';

	/// zh: '启动失败，请检查私人 Wi-Fi 连接和服务状态后重试。'
	String get lanStartFailed => '启动失败，请检查私人 Wi-Fi 连接和服务状态后重试。';

	/// zh: '未能确认服务已停止，请重试停止。'
	String get lanStopFailed => '未能确认服务已停止，请重试停止。';

	/// zh: '停止服务并断开连接'
	String get lanStop => '停止服务并断开连接';

	/// zh: '重试停止'
	String get lanRetryStop => '重试停止';

	/// zh: '有电脑请求连接，点此核对'
	String get lanReviewRequest => '有电脑请求连接，点此核对';

	/// zh: '请求时间 {time}'
	String lanRequestedAt({required Object time}) => '请求时间 ${time}';

	/// zh: '连接请求已过期。如需连接，请在电脑上重新申请。'
	String get lanRequestExpired => '连接请求已过期。如需连接，请在电脑上重新申请。';

	/// zh: '电脑请求连接'
	String get lanRequestTitle => '电脑请求连接';

	/// zh: '浏览器 {browser}'
	String lanBrowser({required Object browser}) => '浏览器 ${browser}';

	/// zh: '验证码 {code}'
	String lanCode({required Object code}) => '验证码 ${code}';

	/// zh: '请核对电脑上的验证码。允许后，此浏览器可访问日记。'
	String get lanCheckRequest => '请核对电脑上的验证码。允许后，此浏览器可访问日记。';

	/// zh: '允许本次连接'
	String get lanAllowOnce => '允许本次连接';

	/// zh: '拒绝'
	String get lanReject => '拒绝';

	/// zh: '日记分类'
	String get manageDiaryCategories => '日记分类';

	/// zh: '待办清单'
	String get manageTaskLists => '待办清单';

	/// zh: '笔记文件夹'
	String get manageNoteFolders => '笔记文件夹';

	/// zh: '尚无待办清单'
	String get manageNoTaskLists => '尚无待办清单';

	/// zh: '清单从已有待办读取'
	String get manageTaskListsScope => '清单从已有待办读取';

	/// zh: '暂时没有可打开的访问记录。'
	String get recentEmpty => '暂时没有可打开的访问记录。';

	/// zh: '无法读取日记访问记录'
	String get recentDiaryReadFailed => '无法读取日记访问记录';

	/// zh: '这一天没有安排待办。'
	String get calendarNoTasks => '这一天没有安排待办。';

	/// zh: '已安排待办 {count} 项'
	String calendarScheduledTaskCount({required Object count}) => '已安排待办 ${count} 项';

	/// zh: '无法读取这一天的日记'
	String get calendarDiaryReadFailed => '无法读取这一天的日记';

	/// zh: '日历暂时无法显示日记'
	String get calendarIndexReadFailed => '日历暂时无法显示日记';

	/// zh: '正在读取日历中的日记…'
	String get calendarIndexLoading => '正在读取日历中的日记…';

	/// zh: '开发预览'
	String get preview => '开发预览';

	/// zh: '我的'
	String get profile => '我的';

	/// zh: '数据同步与备份'
	String get sync => '数据同步与备份';

	/// zh: '定制'
	String get customize => '定制';

	/// zh: '分类管理'
	String get categories => '分类管理';

	/// zh: '筛选日记分类'
	String get categoryFilter => '筛选日记分类';

	/// zh: '归档管理'
	String get archive => '归档管理';

	/// zh: '日历总览'
	String get calendar => '日历总览';

	/// zh: '数据健康检查'
	String get health => '数据健康检查';

	/// zh: '最近访问'
	String get recent => '最近访问';

	/// zh: '隐私与安全'
	String get privacy => '隐私与安全';

	/// zh: '导入与导出'
	String get importExport => '导入与导出';

	/// zh: '设置'
	String get settings => '设置';

	/// zh: '此功能已列入开发规范，当前预览版尚未实现。'
	String get planned => '此功能已列入开发规范，当前预览版尚未实现。';

	/// zh: '新笔记、知识主题和待办目前仅保存在本机，尚未接入 WebDAV 与导出备份。'
	String get localOnlyWarning => '新笔记、知识主题和待办目前仅保存在本机，尚未接入 WebDAV 与导出备份。';

	/// zh: '日记显示方式'
	String get diaryViewMode => '日记显示方式';

	/// zh: '检查概览'
	String get healthOverview => '检查概览';

	/// zh: '异常：{count}'
	String healthIssues({required Object count}) => '异常：${count}';

	/// zh: '待确认：{count}'
	String healthPending({required Object count}) => '待确认：${count}';

	/// zh: '最近检查：{time}'
	String healthLastCheck({required Object time}) => '最近检查：${time}';

	/// zh: '全部'
	String get recycleAll => '全部';

	/// zh: '没有已删除的笔记'
	String get recycleNotesEmpty => '没有已删除的笔记';

	/// zh: '本页只读检查，不自动修复、覆盖或删除数据。'
	String get readOnlyCheck => '本页只读检查，不自动修复、覆盖或删除数据。';

	/// zh: '正在检查'
	String get checking => '正在检查';

	/// zh: '检查失败或发现异常'
	String get checkFailed => '检查失败或发现异常';

	/// zh: '本机数据库快速校验通过'
	String get quickCheckPassed => '本机数据库快速校验通过';

	/// zh: '尚未检查'
	String get notChecked => '尚未检查';

	/// zh: '本地数据库'
	String get localDatabase => '本地数据库';

	/// zh: '深度检查'
	String get runDeepCheck => '深度检查';

	/// zh: '深度检查会读取整个本机数据库，分别核对表与索引结构、外键关联。大型数据库可能需要较长时间。此检查不验证正文内容或备份可恢复性。'
	String get deepCheckScope => '深度检查会读取整个本机数据库，分别核对表与索引结构、外键关联。大型数据库可能需要较长时间。此检查不验证正文内容或备份可恢复性。';

	/// zh: '尚未进行深度检查'
	String get deepCheckPending => '尚未进行深度检查';

	/// zh: '深度检查未完成，无法确认当前状态。请重试。'
	String get deepCheckFailed => '深度检查未完成，无法确认当前状态。请重试。';

	/// zh: '数据库结构、索引与外键检查通过'
	String get deepCheckPassed => '数据库结构、索引与外键检查通过';

	/// zh: '结构与索引检查通过'
	String get deepCheckStructureOk => '结构与索引检查通过';

	/// zh: '发现结构或索引异常'
	String get deepCheckStructureIssue => '发现结构或索引异常';

	/// zh: '未发现外键关联异常'
	String get deepCheckReferencesOk => '未发现外键关联异常';

	/// zh: '发现 {count} 处外键关联异常'
	String deepCheckReferencesIssue({required Object count}) => '发现 ${count} 处外键关联异常';

	/// zh: '上次完成的深度检查'
	String get deepCheckPrevious => '上次完成的深度检查';

	/// zh: '关联异常明细（引用表 → 目标表）'
	String get deepCheckPairs => '关联异常明细（引用表 → 目标表）';

	/// zh: '范围：当前打开数据库的 SQLite quick_check。此结果不代表附件、备份或远端同步健康。'
	String get databaseScope => '范围：当前打开数据库的 SQLite quick_check。此结果不代表附件、备份或远端同步健康。';

	/// zh: '附件完整性'
	String get attachments => '附件完整性';

	/// zh: '检查本机日记附件文件'
	String get runAttachmentFileCheck => '检查本机日记附件文件';

	/// zh: '已找到 {present} 个，缺失 {missing} 个，无法确认 {unverified} 个'
	String attachmentFileCounts({required Object present, required Object missing, required Object unverified}) => '已找到 ${present} 个，缺失 ${missing} 个，无法确认 ${unverified} 个';

	/// zh: '附件内容完整性待确认'
	String get attachmentIntegrityPending => '附件内容完整性待确认';

	/// zh: '仅核对日记附件索引引用的本机原文件是否存在。同一文件只统计一次。文件内容、缩略图、笔记附件与远端副本尚未验证。'
	String get attachmentFileScope => '仅核对日记附件索引引用的本机原文件是否存在。同一文件只统计一次。文件内容、缩略图、笔记附件与远端副本尚未验证。';

	/// zh: '以下列出 {count} 个缺失文件'
	String attachmentMissingNames({required Object count}) => '以下列出 ${count} 个缺失文件';

	/// zh: '附件异常明细'
	String get attachmentIssues => '附件异常明细';

	/// zh: '全部（{count}）'
	String attachmentAllIssues({required Object count}) => '全部（${count}）';

	/// zh: '缺失（{count}）'
	String attachmentMissing({required Object count}) => '缺失（${count}）';

	/// zh: '无法确认（{count}）'
	String attachmentUnverified({required Object count}) => '无法确认（${count}）';

	/// zh: '图片'
	String get attachmentImage => '图片';

	/// zh: '文件'
	String get attachmentFile => '文件';

	/// zh: '未知类型'
	String get attachmentUnknownKind => '未知类型';

	/// zh: '文件名已隐藏'
	String get attachmentHiddenName => '文件名已隐藏';

	/// zh: '缺失 · 本机未找到原文件'
	String get attachmentNotFound => '缺失 · 本机未找到原文件';

	/// zh: '无法确认 · 文件名无效，已跳过'
	String get attachmentInvalidName => '无法确认 · 文件名无效，已跳过';

	/// zh: '无法确认 · 不支持此附件类型，已跳过'
	String get attachmentUnsupportedKind => '无法确认 · 不支持此附件类型，已跳过';

	/// zh: '无法确认 · 读取文件状态失败'
	String get attachmentAccessFailed => '无法确认 · 读取文件状态失败';

	/// zh: '无法确认 · 目标不是普通文件'
	String get attachmentNotFile => '无法确认 · 目标不是普通文件';

	/// zh: '备份有效性'
	String get backups => '备份有效性';

	/// zh: '选择备份 ZIP'
	String get chooseBackupZip => '选择备份 ZIP';

	/// zh: '仅核对本机未加密日记备份 ZIP 的目录和必需条目。条目内容、校验和以及实际恢复均待验证。'
	String get backupStructureScope => '仅核对本机未加密日记备份 ZIP 的目录和必需条目。条目内容、校验和以及实际恢复均待验证。';

	/// zh: '已核对 ZIP 目录'
	String get backupDirectoryChecked => '已核对 ZIP 目录';

	/// zh: '缺少备份所需条目'
	String get backupEntriesMissing => '缺少备份所需条目';

	/// zh: '无法核验 ZIP 目录'
	String get backupStructureUnverified => '无法核验 ZIP 目录';

	/// zh: '可恢复性待验证'
	String get backupRestorePending => '可恢复性待验证';

	/// zh: '检查文件：{name}'
	String backupCheckedFile({required Object name}) => '检查文件：${name}';

	/// zh: '目录条目：{count}'
	String backupZipEntryCount({required Object count}) => '目录条目：${count}';

	/// zh: '备份结构明细'
	String get backupDetails => '备份结构明细';

	/// zh: '普通包目录检查 · 未发现完整历史标记，仅核对基础清单'
	String get backupOrdinaryScope => '普通包目录检查 · 未发现完整历史标记，仅核对基础清单';

	/// zh: '检测到历史标记 · 完整历史包需要以下三项'
	String get backupHistoryScope => '检测到历史标记 · 完整历史包需要以下三项';

	/// zh: '无法确认备份类型和必需项是否存在'
	String get backupUnknownScope => '无法确认备份类型和必需项是否存在';

	/// zh: '目录中已找到'
	String get backupMarkerFound => '目录中已找到';

	/// zh: '缺失'
	String get backupMarkerMissing => '缺失';

	/// zh: '无法确认'
	String get backupMarkerUnknown => '无法确认';

	/// zh: '无法检查备份文件，请重试。'
	String get backupOpenFailed => '无法检查备份文件，请重试。';

	/// zh: '同步一致性'
	String get syncConsistency => '同步一致性';

	/// zh: '本机与远端的一致性待验证'
	String get syncConsistencyPending => '本机与远端的一致性待验证';

	/// zh: '检查 WebDAV 清单'
	String get runSyncManifestCheck => '检查 WebDAV 清单';

	/// zh: '只读取当前 WebDAV 同步清单的元数据。清单内容、版本和附件一致性待验证。'
	String get syncManifestScope => '只读取当前 WebDAV 同步清单的元数据。清单内容、版本和附件一致性待验证。';

	/// zh: '已读取 WebDAV 清单元数据'
	String get syncManifestMetadataReceived => '已读取 WebDAV 清单元数据';

	/// zh: '无法确认 WebDAV 清单元数据'
	String get syncManifestMetadataUnknown => '无法确认 WebDAV 清单元数据';

	/// zh: '请先在同步设置中启用并配置 WebDAV'
	String get syncManifestNeedsWebDav => '请先在同步设置中启用并配置 WebDAV';

	/// zh: 'WebDAV 鉴权失败'
	String get syncManifestAuthFailed => 'WebDAV 鉴权失败';

	/// zh: '读取 WebDAV 清单元数据失败'
	String get syncManifestCheckFailed => '读取 WebDAV 清单元数据失败';

	/// zh: '本机暂无同步成功记录'
	String get syncNoRecordedSuccess => '本机暂无同步成功记录';

	/// zh: '尚未验证'
	String get unverified => '尚未验证';

	/// zh: '快速检查'
	String get runLocalCheck => '快速检查';

	/// zh: '检查时间和结果仅用于当前页面展示；完整检查历史与四类诊断继续开发。'
	String get healthLimits => '检查时间和结果仅用于当前页面展示；完整检查历史与四类诊断继续开发。';

	/// zh: '记录足迹'
	String get footprint => '记录足迹';

	/// zh: '刷新'
	String get refresh => '刷新';

	/// zh: '统计读取失败，请重试'
	String get statsUnavailable => '统计读取失败，请重试';

	/// zh: '点按日期，只读查看当天仍可见的本机记录。'
	String get footprintHint => '点按日期，只读查看当天仍可见的本机记录。';

	/// zh: '当天没有可查看的记录'
	String get footprintEmpty => '当天没有可查看的记录';

	/// zh: '这条记录已不可查看'
	String get footprintGone => '这条记录已不可查看';

	/// zh: '记录读取失败'
	String get footprintError => '记录读取失败';

	/// zh: '只读正文'
	String get footprintRead => '只读正文';

	/// zh: '没有可显示的文字'
	String get footprintNoText => '没有可显示的文字';

	/// zh: '最近 84 天的日记及长期记录写作足迹；不包含普通笔记编辑历史。'
	String get heatmapScope => '最近 84 天的日记及长期记录写作足迹；不包含普通笔记编辑历史。';

	/// zh: '未获取'
	String get notAvailable => '未获取';

	/// zh: '普通日记字数'
	String get diaryWords => '普通日记字数';

	/// zh: '普通笔记字数'
	String get noteWords => '普通笔记字数';

	/// zh: '长期记录字数'
	String get longWords => '长期记录字数';

	/// zh: '累计总字数'
	String get totalWords => '累计总字数';

	/// zh: '普通日记'
	String get diaries => '普通日记';

	/// zh: '普通笔记'
	String get notes => '普通笔记';

	/// zh: '长期记录'
	String get longRecords => '长期记录';

	/// zh: '知识主题'
	String get topics => '知识主题';

	/// zh: '待办总数'
	String get tasks => '待办总数';

	/// zh: '已完成待办'
	String get tasksCompleted => '已完成待办';

	/// zh: '近六个月趋势'
	String get reviewTrend => '近六个月趋势';

	/// zh: '写作'
	String get reviewWriting => '写作';

	/// zh: '知识'
	String get reviewKnowledge => '知识';

	/// zh: '待办'
	String get reviewTasks => '待办';

	/// zh: '使用'
	String get reviewUsage => '使用';

	/// zh: '日记及长期追加篇数'
	String get reviewWritingScope => '日记及长期追加篇数';

	/// zh: '新增笔记和知识主题数'
	String get reviewKnowledgeScope => '新增笔记和知识主题数';

	/// zh: '有完成日期的已完成待办数'
	String get reviewTasksScope => '有完成日期的已完成待办数';

	/// zh: '尚未积累本机前台使用时长。'
	String get reviewUsageUnavailable => '尚未积累本机前台使用时长。';

	/// zh: '仅统计本机 DailyNotes 主页面就绪后处于前台可交互状态的时长，按本地月份汇总。未记录的月份显示“—”，不补算历史。'
	String get usageScope => '仅统计本机 DailyNotes 主页面就绪后处于前台可交互状态的时长，按本地月份汇总。未记录的月份显示“—”，不补算历史。';

	/// zh: '本机累计前台时长'
	String get usageTotal => '本机累计前台时长';

	/// zh: '本年前台时长'
	String get usageYear => '本年前台时长';

	/// zh: '{hours}小时{minutes}分{seconds}秒'
	String usageFormat({required Object hours, required Object minutes, required Object seconds}) => '${hours}小时${minutes}分${seconds}秒';

	/// zh: '本机使用时长暂不可用'
	String get usageError => '本机使用时长暂不可用';

	/// zh: '{year} 年记录回顾'
	String reviewAnnual({required Object year}) => '${year} 年记录回顾';

	/// zh: '管理'
	String get recycleManage => '管理';

	/// zh: '完成'
	String get recycleDone => '完成';

	/// zh: '管理当前筛选中的普通笔记。'
	String get recycleManageNotes => '管理当前筛选中的普通笔记。';

	/// zh: '全选'
	String get recycleSelectAll => '全选';

	/// zh: '取消全选'
	String get recycleDeselectAll => '取消全选';

	/// zh: '恢复所选（{count}）'
	String recycleRestoreSelected({required Object count}) => '恢复所选（${count}）';

	/// zh: '正在恢复…'
	String get recycleRestoring => '正在恢复…';

	/// zh: '批量恢复结果'
	String get recycleRestoreResult => '批量恢复结果';

	/// zh: '已恢复 {restored} 项，未完成 {failed} 项。'
	String recycleRestoreCounts({required Object restored, required Object failed}) => '已恢复 ${restored} 项，未完成 ${failed} 项。';

	/// zh: '所选笔记第 {position} 篇：{title}'
	String recycleRestoreSelectedNote({required Object position, required Object title}) => '所选笔记第 ${position} 篇：${title}';

	/// zh: '以下主题仍在回收站，关联暂不显示：{names}'
	String recycleRestoreTrashedTopicLinks({required Object names}) => '以下主题仍在回收站，关联暂不显示：${names}';

	/// zh: '{count} 个主题未找到，对应关联未恢复。'
	String recycleRestoreMissingTopicLinks({required Object count}) => '${count} 个主题未找到，对应关联未恢复。';

	/// zh: '、'
	String get recycleRestoreTopicListSeparator => '、';

	/// zh: '记录状态已变化，请核对后重新选择。'
	String get recycleRevisionConflict => '记录状态已变化，请核对后重新选择。';

	/// zh: '原文件夹不可用，请单独恢复并检查归属。'
	String get recycleFolderConflict => '原文件夹不可用，请单独恢复并检查归属。';

	/// zh: '恢复当天'
	String get longRecycleRestoreDay => '恢复当天';

	/// zh: '{day} · {count} 条待恢复追加'
	String longRecycleDayPreview({required Object day, required Object count}) => '${day} · ${count} 条待恢复追加';

	/// zh: '长期记录回收站'
	String get longRecycle => '长期记录回收站';

	/// zh: '已删除的整条记录'
	String get longRecycleTopics => '已删除的整条记录';

	/// zh: '已删除的单次追加'
	String get longRecycleAppends => '已删除的单次追加';

	/// zh: '请先恢复所属长期记录。'
	String get longRecycleNeedsParent => '请先恢复所属长期记录。';

	/// zh: '查看所属记录'
	String get longRecycleViewParent => '查看所属记录';

	/// zh: '恢复所属记录'
	String get longRecycleRestoreParent => '恢复所属记录';

	/// zh: '只恢复这条长期记录。已删除的追加仍留在回收站，需要单独恢复。'
	String get longRecycleParentScope => '只恢复这条长期记录。已删除的追加仍留在回收站，需要单独恢复。';

	/// zh: '找不到所属长期记录。'
	String get longRecycleMissingParent => '找不到所属长期记录。';

	/// zh: '暂无可恢复的整条记录或单次追加。'
	String get longRecycleEmpty => '暂无可恢复的整条记录或单次追加。';

	/// zh: '无法读取长期记录回收站，请刷新重试。'
	String get longRecycleLoadFailed => '无法读取长期记录回收站，请刷新重试。';

	/// zh: '已恢复到本机。'
	String get longRecycleRestored => '已恢复到本机。';

	/// zh: '回收站'
	String get recycle => '回收站';

	/// zh: '原有日记回顾与管理'
	String get originalReview => '原有日记回顾与管理';

	/// zh: '恢复失败，内容仍保留'
	String get restoreFailed => '恢复失败，内容仍保留';

	/// zh: '已恢复到知识库首页，原父级未一起恢复。'
	String get recycleTopicRestoredToRoot => '已恢复到知识库首页，原父级未一起恢复。';

	/// zh: '仍有 {count} 篇关联笔记在回收站，未自动恢复。手动恢复原笔记后，关联会重新显示。'
	String recycleTopicPendingNotes({required Object count}) => '仍有 ${count} 篇关联笔记在回收站，未自动恢复。手动恢复原笔记后，关联会重新显示。';

	/// zh: '核对主题层级'
	String get recycleTopicPreview => '核对主题层级';

	/// zh: '一同恢复的子主题'
	String get recycleTopicIncluded => '一同恢复的子主题';

	/// zh: '删除时已上移的子主题'
	String get recycleTopicPromoted => '删除时已上移的子主题';

	/// zh: '有 {count} 个子主题在删除后发生过变化，已保留当前位置。'
	String recycleTopicSkipped({required Object count}) => '有 ${count} 个子主题在删除后发生过变化，已保留当前位置。';

	/// zh: '有 {count} 篇原笔记已不存在，无法恢复对应关联。'
	String recycleTopicMissingNotes({required Object count}) => '有 ${count} 篇原笔记已不存在，无法恢复对应关联。';

	/// zh: '请核对回收站及原位置，再尝试恢复。'
	String get restoreCheckAfterFailure => '请核对回收站及原位置，再尝试恢复。';

	/// zh: '无标题'
	String get untitled => '无标题';

	/// zh: '恢复'
	String get restore => '恢复';

	/// zh: '日记回收站'
	String get diaryRecycle => '日记回收站';

	/// zh: '下列笔记、待办和知识主题永久保留至主动处理。预览版提供恢复，暂不开放永久删除与清空。'
	String get recycleScope => '下列笔记、待办和知识主题永久保留至主动处理。预览版提供恢复，暂不开放永久删除与清空。';

	/// zh: '没有已删除的笔记、待办或知识主题'
	String get recycleEmpty => '没有已删除的笔记、待办或知识主题';

	/// zh: '日记'
	String get archiveDiary => '日记';

	/// zh: '笔记'
	String get archiveNotes => '笔记';

	/// zh: '长期记录'
	String get archiveLongRecords => '长期记录';

	/// zh: '暂无已归档的日记。'
	String get archiveDiaryEmpty => '暂无已归档的日记。';

	/// zh: '这里还没有已归档的笔记。'
	String get archiveNotesEmpty => '这里还没有已归档的笔记。';

	/// zh: '暂无已归档的长期记录。'
	String get archiveLongRecordsEmpty => '暂无已归档的长期记录。';

	/// zh: '归档状态读取失败，请重试。'
	String get archiveLoadFailed => '归档状态读取失败，请重试。';

	/// zh: '归档状态目前仅保存在本机。'
	String get archiveLocalOnly => '归档状态目前仅保存在本机。';
}

// Path: diary
class Translations$diary$zh {
	Translations$diary$zh.internal(this._root);

	final Translations _root; // ignore: unused_field

	// Translations

	/// zh: '这里一片荒芜'
	String get tabViewEmpty => '这里一片荒芜';

	/// zh: '视图模式'
	String get pageViewModeButton => '视图模式';

	/// zh: '无分类'
	String get categoryNoCategory => '无分类';

	/// zh: '全部分类'
	String get allCategories => '全部分类';

	/// zh: '全部'
	String get categoryAll => '全部';

	/// zh: '颜色'
	String get categoryColorLabel => '颜色';

	/// zh: '搜索'
	String get search => '搜索';

	/// zh: '共有 {count} 篇'
	String searchResult({required Object count}) => '共有 ${count} 篇';

	/// zh: '耗时 {ms}ms'
	String searchTime({required Object ms}) => '耗时 ${ms}ms';

	/// zh: '全部时间'
	String get rangeAll => '全部时间';

	/// zh: '近 30 天'
	String get rangeLast30 => '近 30 天';

	/// zh: '今年'
	String get rangeThisYear => '今年';

	/// zh: '相关度'
	String get searchSortRelevance => '相关度';

	/// zh: '最新'
	String get searchSortNewest => '最新';

	/// zh: '最早'
	String get searchSortOldest => '最早';

	/// zh: '没有匹配的日记'
	String get searchNoResult => '没有匹配的日记';

	/// zh: '搜索历史'
	String get searchHistory => '搜索历史';

	/// zh: '清空'
	String get searchHistoryClear => '清空';

	/// zh: '暂无搜索历史'
	String get searchHistoryEmpty => '暂无搜索历史';

	/// zh: '时间线'
	String get viewModeTimeline => '时间线';

	/// zh: '信息流'
	String get viewModeFeed => '信息流';

	/// zh: '日记不存在或已删除'
	String get linkNotFound => '日记不存在或已删除';

	/// zh: '知识图谱'
	String get knowledgeGraph => '知识图谱';

	/// zh: '{nodes} 篇 · {edges} 条链接'
	String graphCount({required Object nodes, required Object edges}) => '${nodes} 篇 · ${edges} 条链接';

	/// zh: '近一年'
	String get graphTimeLast365 => '近一年';

	/// zh: '打开日记'
	String get graphOpenDiary => '打开日记';

	/// zh: '布局风格'
	String get graphStyle => '布局风格';

	/// zh: '稀疏'
	String get graphStyleSparse => '稀疏';

	/// zh: '标准'
	String get graphStyleNormal => '标准';

	/// zh: '稠密'
	String get graphStyleDense => '稠密';

	/// zh: '视图'
	String get graphView => '视图';

	/// zh: '着色'
	String get graphColorBy => '着色';

	/// zh: '时间'
	String get graphColorByTime => '时间';

	/// zh: '素色'
	String get graphColorByPlain => '素色';

	/// zh: '显示标题'
	String get graphShowLabels => '显示标题';

	/// zh: '回到全景'
	String get graphResetCamera => '回到全景';

	/// zh: '还没有双链'
	String get graphEmptyTitle => '还没有双链';

	/// zh: '在日记里输入 [[ 引用另一篇日记，它们就会出现在这里'
	String get graphEmptyDesc => '在日记里输入 [[ 引用另一篇日记，它们就会出现在这里';

	/// zh: '写一篇日记'
	String get graphEmptyAction => '写一篇日记';

	/// zh: '当前筛选下没有链接'
	String get graphFilterEmpty => '当前筛选下没有链接';

	/// zh: '清除筛选'
	String get graphClearFilter => '清除筛选';

	/// zh: '关系图'
	String get graphLocal => '关系图';

	/// zh: '出链'
	String get graphOutgoing => '出链';

	/// zh: '入链'
	String get graphIncoming => '入链';

	/// zh: '{count} 条出链'
	String graphOutgoingCount({required Object count}) => '${count} 条出链';

	/// zh: '{count} 条入链'
	String graphIncomingCount({required Object count}) => '${count} 条入链';

	/// zh: '以此为中心'
	String get graphSetAsCenter => '以此为中心';

	/// zh: '回到中心'
	String get graphBackToCenter => '回到中心';

	/// zh: '链接'
	String get graphLinks => '链接';

	/// zh: '这篇日记还没有关联'
	String get graphNoLocalLinks => '这篇日记还没有关联';

	/// zh: '搜索分类'
	String get categorySearchHint => '搜索分类';

	/// zh: '全部日记'
	String get categoryAllDiary => '全部日记';

	/// zh: '没有匹配的分类'
	String get categoryNoMatch => '没有匹配的分类';

	/// zh: '正在同步分类…'
	String get categorySyncingPlaceholder => '正在同步分类…';

	/// zh: '管理分类'
	String get categoryManageEntry => '管理分类';

	/// zh: '排序'
	String get sortTitle => '排序';

	/// zh: '最新在前'
	String get sortNewestFirst => '最新在前';

	/// zh: '最早在前'
	String get sortOldestFirst => '最早在前';

	/// zh: '最近修改在前'
	String get sortModifiedFirst => '最近修改在前';

	/// zh: '(other) {{count} 篇}'
	String timelineMonthCount({required num count}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('zh'))(count,
		other: '${count} 篇',
	);

	/// zh: '近 7 天'
	String get rangeLast7 => '近 7 天';

	/// zh: '分类管理'
	String get categoryManagerTitle => '分类管理';

	/// zh: '已创建「{name}」'
	String categoryCreated({required Object name}) => '已创建「${name}」';

	/// zh: '创建失败'
	String get categoryCreateFailed => '创建失败';

	/// zh: '已重命名为「{name}」'
	String categoryRenamed({required Object name}) => '已重命名为「${name}」';

	/// zh: '重命名失败'
	String get categoryRenameFailed => '重命名失败';

	/// zh: '删除分类？'
	String get categoryDeleteTitle => '删除分类？';

	/// zh: '「{name}」下仍有日记（含回收站）时不可删除，日记本身不受影响。'
	String categoryDeleteMessage({required Object name}) => '「${name}」下仍有日记（含回收站）时不可删除，日记本身不受影响。';

	/// zh: '已删除'
	String get categoryDeleted => '已删除';

	/// zh: '仍有日记（含回收站），无法删除'
	String get categoryDeleteBlocked => '仍有日记（含回收站），无法删除';

	/// zh: '暂无分类'
	String get categoryEmpty => '暂无分类';

	/// zh: '新建分类'
	String get categoryNew => '新建分类';

	/// zh: '{count} 篇日记'
	String categoryDiaryCount({required Object count}) => '${count} 篇日记';

	/// zh: '暂无日记'
	String get categoryNoDiary => '暂无日记';

	/// zh: '重命名'
	String get rename => '重命名';

	/// zh: '分类名称'
	String get categoryNameHint => '分类名称';

	/// zh: '分类名称不能为空'
	String get categoryNameEmpty => '分类名称不能为空';

	/// zh: '回收站'
	String get recycleTitle => '回收站';

	/// zh: '清空回收站'
	String get recycleClear => '清空回收站';

	/// zh: '已恢复'
	String get recycleRestored => '已恢复';

	/// zh: '恢复失败'
	String get recycleRestoreFailed => '恢复失败';

	/// zh: '彻底删除？'
	String get recyclePurgeTitle => '彻底删除？';

	/// zh: '此操作不可恢复，日记将永久消失。'
	String get recyclePurgeMessage => '此操作不可恢复，日记将永久消失。';

	/// zh: '彻底删除'
	String get recyclePurgeConfirm => '彻底删除';

	/// zh: '已永久删除'
	String get recyclePurged => '已永久删除';

	/// zh: '删除失败'
	String get recyclePurgeFailed => '删除失败';

	/// zh: '清空回收站？'
	String get recycleClearTitle => '清空回收站？';

	/// zh: '将永久删除 {count} 条日记。此操作不可恢复。'
	String recycleClearMessage({required Object count}) => '将永久删除 ${count} 条日记。此操作不可恢复。';

	/// zh: '清空'
	String get recycleClearConfirm => '清空';

	/// zh: '已清空 {count} 条'
	String recycleCleared({required Object count}) => '已清空 ${count} 条';

	/// zh: '回收站为空'
	String get recycleEmpty => '回收站为空';

	/// zh: '恢复'
	String get recycleRestore => '恢复';

	/// zh: '日记管理'
	String get managerTitle => '日记管理';

	/// zh: '已选 {count}'
	String managerSelected({required Object count}) => '已选 ${count}';

	/// zh: '批量移入回收站'
	String get managerBatchRecycle => '批量移入回收站';

	/// zh: '当前筛选下没有日记'
	String get managerEmpty => '当前筛选下没有日记';

	/// zh: '批量移入回收站？'
	String get managerRecycleTitle => '批量移入回收站？';

	/// zh: '共 {count} 条日记将被移入回收站，可在「回收站」内恢复。'
	String managerRecycleMessage({required Object count}) => '共 ${count} 条日记将被移入回收站，可在「回收站」内恢复。';

	/// zh: '移入回收站'
	String get managerRecycleConfirm => '移入回收站';

	/// zh: '已移入回收站 {done} / {total}'
	String managerRecycled({required Object done, required Object total}) => '已移入回收站 ${done} / ${total}';

	/// zh: '全部'
	String get managerAll => '全部';

	/// zh: '足迹'
	String get mapTitle => '足迹';

	/// zh: '地点'
	String get mapPlaces => '地点';

	/// zh: '暂无足迹'
	String get mapEmpty => '暂无足迹';

	/// zh: '全屏'
	String get mapExpand => '全屏';

	/// zh: '显示全部'
	String get mapFitAll => '显示全部';

	/// zh: '地图源'
	String get mapSource => '地图源';

	/// zh: '选择地图源'
	String get mapChooseSource => '选择地图源';

	/// zh: '天地图'
	String get mapSourceTianditu => '天地图';

	/// zh: '天地图 Key'
	String get mapTiandituKey => '天地图 Key';

	/// zh: '天地图需要 Key'
	String get mapTiandituNoKey => '天地图需要 Key';

	/// zh: '地图加载失败'
	String get mapLoadFailed => '地图加载失败';

	/// zh: '添加标签'
	String get addTag => '添加标签';

	/// zh: '标签名'
	String get tagNameHint => '标签名';

	/// zh: '添加'
	String get add => '添加';

	/// zh: '获取天气失败，请稍后重试'
	String get weatherFailed => '获取天气失败，请稍后重试';

	/// zh: '已获取天气：{weather}'
	String weatherFetched({required Object weather}) => '已获取天气：${weather}';

	/// zh: '自动获取'
	String get weatherAuto => '自动获取';

	/// zh: '清除天气'
	String get weatherClear => '清除天气';

	/// zh: '获取位置失败，请稍后重试'
	String get positionFailed => '获取位置失败，请稍后重试';

	/// zh: '尚未配置和风天气，请前往设置 - 第三方服务填写'
	String get qweatherNotConfigured => '尚未配置和风天气，请前往设置 - 第三方服务填写';

	/// zh: '未授予定位权限，无法获取位置'
	String get positionPermissionDenied => '未授予定位权限，无法获取位置';

	/// zh: '定位权限已被拒绝，请前往系统设置开启'
	String get positionPermissionForever => '定位权限已被拒绝，请前往系统设置开启';

	/// zh: '系统定位服务未开启'
	String get positionServiceOff => '系统定位服务未开启';

	/// zh: '正在定位'
	String get positionLocating => '正在定位';

	/// zh: '自动获取'
	String get positionAuto => '自动获取';

	/// zh: '新建常用地点'
	String get positionNewPlace => '新建常用地点';

	/// zh: '管理常用地点'
	String get positionManagePlaces => '管理常用地点';

	/// zh: '清除位置'
	String get positionClear => '清除位置';

	/// zh: '常用地点'
	String get placeManagerTitle => '常用地点';

	/// zh: '搜索地点'
	String get placeSearchHint => '搜索地点';

	/// zh: '没有匹配的地点'
	String get placeNoMatch => '没有匹配的地点';

	/// zh: '还没有常用地点'
	String get placeEmpty => '还没有常用地点';

	/// zh: '新建地点'
	String get placeNew => '新建地点';

	/// zh: '新建常用地点'
	String get placeCreateTitle => '新建常用地点';

	/// zh: '编辑常用地点'
	String get placeEditTitle => '编辑常用地点';

	/// zh: '名称'
	String get placeNameLabel => '名称';

	/// zh: '名称不能为空'
	String get placeNameEmpty => '名称不能为空';

	/// zh: '更新为当前位置'
	String get placeRelocate => '更新为当前位置';

	/// zh: '图标'
	String get placeIconLabel => '图标';

	/// zh: '{meters} m'
	String placeDistanceMeters({required Object meters}) => '${meters} m';

	/// zh: '{km} km'
	String placeDistanceKilometers({required Object km}) => '${km} km';

	/// zh: '{count} 篇日记'
	String placeDiaryCount({required Object count}) => '${count} 篇日记';

	/// zh: '暂无日记'
	String get placeNoDiary => '暂无日记';

	/// zh: '删除「{name}」？'
	String placeDeleteTitle({required Object name}) => '删除「${name}」？';

	/// zh: '仍有日记（含回收站）使用「{name}」时不可删除，日记本身不受影响。'
	String placeDeleteMessage({required Object name}) => '仍有日记（含回收站）使用「${name}」时不可删除，日记本身不受影响。';

	/// zh: '仍有日记（含回收站），无法删除'
	String get placeDeleteBlocked => '仍有日记（含回收站），无法删除';

	/// zh: '已添加「{name}」'
	String placeCreated({required Object name}) => '已添加「${name}」';

	/// zh: '已保存'
	String get placeSaved => '已保存';

	/// zh: '已删除'
	String get placeDeleted => '已删除';

	/// zh: '保存失败'
	String get placeSaveFailed => '保存失败';

	/// zh: '距此 {distance}'
	String placeDistanceAway({required Object distance}) => '距此 ${distance}';

	/// zh: '主页'
	String get home => '主页';

	/// zh: '后退'
	String get goBack => '后退';

	/// zh: '前进'
	String get goForward => '前进';

	/// zh: '编辑'
	String get edit => '编辑';

	/// zh: '分享'
	String get share => '分享';

	/// zh: '问问助手'
	String get askAssistant => '问问助手';

	/// zh: '已在回收站'
	String get citationRecycled => '已在回收站';

	/// zh: '目录'
	String get outline => '目录';

	/// zh: '{count} 字'
	String wordCount({required Object count}) => '${count} 字';

	/// zh: '保存中'
	String get saving => '保存中';

	/// zh: '已保存'
	String get saved => '已保存';

	/// zh: '未保存'
	String get unsaved => '未保存';

	/// zh: '保存失败'
	String get saveFailed => '保存失败';

	/// zh: '未知分类'
	String get unknownCategory => '未知分类';

	/// zh: '升级后需重建索引，旧日记正文才能被搜索到'
	String get searchReindexHint => '升级后需重建索引，旧日记正文才能被搜索到';

	/// zh: '重建'
	String get searchReindex => '重建';

	/// zh: '自动保存'
	String get autoSaved => '自动保存';

	/// zh: '回到今天'
	String get calendarBackToToday => '回到今天';

	/// zh: '这天没有写'
	String get calendarEmptyDay => '这天没有写';

	/// zh: '年视图'
	String get calendarYearView => '年视图';

	/// zh: '月视图'
	String get calendarMonthView => '月视图';
}

// Path: editor
class Translations$editor$zh {
	Translations$editor$zh.internal(this._root);

	final Translations _root; // ignore: unused_field

	// Translations

	/// zh: '音频文件错误'
	String get audioFileError => '音频文件错误';

	/// zh: '当前平台暂不支持编辑器'
	String get unsupportedPlatform => '当前平台暂不支持编辑器';

	/// zh: '编辑器加载失败 {error}'
	String loadFailed({required Object error}) => '编辑器加载失败\n${error}';

	/// zh: '选择分类'
	String get pickCategory => '选择分类';

	/// zh: '不分类'
	String get noCategory => '不分类';

	/// zh: '升级数据迁移'
	String get migrationTitle => '升级数据迁移';

	/// zh: '2.8.0 更换了数据引擎与编辑器，需要完成一次数据迁移才能继续使用。'
	String get migrationIntro => '2.8.0 更换了数据引擎与编辑器，需要完成一次数据迁移才能继续使用。';

	/// zh: '数据库引擎升级'
	String get migrationStepEngine => '数据库引擎升级';

	/// zh: '日记、分类、字体等全部数据搬入新数据库'
	String get migrationStepEngineDesc => '日记、分类、字体等全部数据搬入新数据库';

	/// zh: '日记格式转换'
	String get migrationStepEditor => '日记格式转换';

	/// zh: '旧格式正文转换为新编辑器格式，转换前自动备份原文'
	String get migrationStepEditorDesc => '旧格式正文转换为新编辑器格式，转换前自动备份原文';

	/// zh: '新版编辑器需要把日记升级到新格式，完成后才能继续使用。'
	String get migrationContentIntro => '新版编辑器需要把日记升级到新格式，完成后才能继续使用。';

	/// zh: '日记格式升级'
	String get migrationStepContent => '日记格式升级';

	/// zh: '升级到新版编辑器格式，升级前自动备份全部日记'
	String get migrationStepContentDesc => '升级到新版编辑器格式，升级前自动备份全部日记';

	/// zh: '全部日记已升级到新格式'
	String get migrationContentDoneSubtitle => '全部日记已升级到新格式';

	/// zh: '开始迁移'
	String get migrationStart => '开始迁移';

	/// zh: '退出应用'
	String get migrationExit => '退出应用';

	/// zh: '迁移过程中请勿退出应用；迁移成功前不会删除任何旧数据'
	String get migrationLandingNote => '迁移过程中请勿退出应用；迁移成功前不会删除任何旧数据';

	/// zh: '正在迁移数据'
	String get migrationRunningTitle => '正在迁移数据';

	/// zh: '请保持应用在前台，不要关闭应用'
	String get migrationRunningSubtitle => '请保持应用在前台，不要关闭应用';

	/// zh: '完成'
	String get migrationStageDone => '完成';

	/// zh: '未开始'
	String get migrationStagePending => '未开始';

	/// zh: '失败'
	String get migrationStageFailed => '失败';

	/// zh: '{count} 篇失败'
	String migrationStageFailedCount({required Object count}) => '${count} 篇失败';

	/// zh: '迁移成功前不会删除任何旧数据'
	String get migrationDataSafeNote => '迁移成功前不会删除任何旧数据';

	/// zh: '部分数据迁移失败'
	String get migrationFailedTitle => '部分数据迁移失败';

	/// zh: '{count} 篇日记迁移失败，其余已完成。原文已自动备份，重试不会丢失数据。'
	String migrationFailedSubtitle({required Object count}) => '${count} 篇日记迁移失败，其余已完成。原文已自动备份，重试不会丢失数据。';

	/// zh: '迁移出错'
	String get migrationErrorTitle => '迁移出错';

	/// zh: '迁移过程中出现错误。原文已自动备份，重试不会丢失数据。'
	String get migrationErrorSubtitle => '迁移过程中出现错误。原文已自动备份，重试不会丢失数据。';

	/// zh: '重试'
	String get migrationRetry => '重试';

	/// zh: '分享失败日志'
	String get migrationShareLog => '分享失败日志';

	/// zh: '日志仅包含错误信息，不含日记内容；迁移成功前不会删除任何旧数据'
	String get migrationFailedNote => '日志仅包含错误信息，不含日记内容；迁移成功前不会删除任何旧数据';

	/// zh: '迁移完成'
	String get migrationDoneTitle => '迁移完成';

	/// zh: '全部数据已迁入新引擎，旧数据已自动备份保留'
	String get migrationDoneSubtitle => '全部数据已迁入新引擎，旧数据已自动备份保留';

	/// zh: '日记'
	String get migrationSummaryDiaries => '日记';

	/// zh: '{count} 篇'
	String migrationSummaryDiariesCount({required Object count}) => '${count} 篇';

	/// zh: '分类'
	String get migrationSummaryCategories => '分类';

	/// zh: '{count} 个'
	String migrationSummaryCategoriesCount({required Object count}) => '${count} 个';

	/// zh: '媒体与字体'
	String get migrationSummaryMedia => '媒体与字体';

	/// zh: '已迁移'
	String get migrationSummaryMigrated => '已迁移';

	/// zh: '开始使用'
	String get migrationEnter => '开始使用';

	late final Translations$editor$toolbar$zh toolbar = Translations$editor$toolbar$zh.internal(_root);
}

// Path: export
class Translations$export$zh {
	Translations$export$zh.internal(this._root);

	final Translations _root; // ignore: unused_field

	// Translations

	/// zh: '导入与导出'
	String get pageTitle => '导入与导出';

	/// zh: '导出'
	String get sectionExport => '导出';

	/// zh: '导入'
	String get sectionImport => '导入';

	/// zh: '备份'
	String get sectionBackup => '备份';

	/// zh: 'DOCX'
	String get formatDocx => 'DOCX';

	/// zh: '导出备份'
	String get backupExport => '导出备份';

	/// zh: '打包全部日记与媒体'
	String get backupExportSubtitle => '打包全部日记与媒体';

	/// zh: '从备份恢复'
	String get restoreFromBackup => '从备份恢复';

	/// zh: '按修改时间合并'
	String get backupRestoreSubtitle => '按修改时间合并';

	/// zh: '备份与本地数据按最后修改时间合并，较新的条目覆盖较旧的。'
	String get restoreConfirmMessage => '备份与本地数据按最后修改时间合并，较新的条目覆盖较旧的。';

	/// zh: '恢复'
	String get restoreConfirmLabel => '恢复';

	/// zh: '正在恢复…'
	String get restoring => '正在恢复…';

	/// zh: '恢复完成：{summary}'
	String restoreDone({required Object summary}) => '恢复完成：${summary}';

	/// zh: '日记 {diary} 条 / 分类 {category} 条 / 媒体 {media} 个'
	String restoreSummary({required Object diary, required Object category, required Object media}) => '日记 ${diary} 条 / 分类 ${category} 条 / 媒体 ${media} 个';

	/// zh: '{base}，跳过 {skipped} 条（本机内容更新）'
	String restoreSummarySkipped({required Object base, required Object skipped}) => '${base}，跳过 ${skipped} 条（本机内容更新）';

	/// zh: '{base}，失败 {failed} 条'
	String restoreSummaryFailed({required Object base, required Object failed}) => '${base}，失败 ${failed} 条';

	/// zh: '恢复未全部成功：{summary}。请检查存储空间与网络后重试，不要据此删除旧设备的数据'
	String restorePartial({required Object summary}) => '恢复未全部成功：${summary}。请检查存储空间与网络后重试，不要据此删除旧设备的数据';

	/// zh: '恢复已停止（未完成）：{summary}'
	String restoreStopped({required Object summary}) => '恢复已停止（未完成）：${summary}';

	/// zh: '恢复失败：{error}'
	String restoreFailed({required Object error}) => '恢复失败：${error}';

	/// zh: '正在打包备份…'
	String get packingBackup => '正在打包备份…';

	/// zh: '备份已生成'
	String get backupReady => '备份已生成';

	/// zh: '导出失败：{error}'
	String failed({required Object error}) => '导出失败：${error}';

	/// zh: '产物不见了，请重试'
	String get artifactMissing => '产物不见了，请重试';

	/// zh: '已生成'
	String get generated => '已生成';

	/// zh: '导出为 Markdown'
	String get titleMarkdown => '导出为 Markdown';

	/// zh: '导出为 DOCX'
	String get titleDocx => '导出为 DOCX';

	/// zh: '导出为 PDF'
	String get titlePdf => '导出为 PDF';

	/// zh: '范围'
	String get sectionScope => '范围';

	/// zh: '选择日记'
	String get selectDiaries => '选择日记';

	/// zh: '统计中…'
	String get counting => '统计中…';

	/// zh: '{count} 篇'
	String entryCount({required Object count}) => '${count} 篇';

	/// zh: '合并成一个文件'
	String get mergeIntoOneFile => '合并成一个文件';

	/// zh: '关闭后每篇一个文件'
	String get mergeSubtitle => '关闭后每篇一个文件';

	/// zh: '文件名模板'
	String get fileNameTemplate => '文件名模板';

	/// zh: '可用占位符：{date} 日期、{title} 标题、{id} 日记 id'
	String fileNameTemplateHint({required Object date, required Object title, required Object id}) => '可用占位符：${date} 日期、${title} 标题、${id} 日记 id';

	/// zh: '模板不能为空'
	String get templateEmpty => '模板不能为空';

	/// zh: '内容'
	String get sectionContent => '内容';

	/// zh: '标题'
	String get includeTitle => '标题';

	/// zh: '日期与天气'
	String get includeMeta => '日期与天气';

	/// zh: '内嵌图片'
	String get mediaEmbed => '内嵌图片';

	/// zh: '只写占位文字'
	String get mediaPlaceholder => '只写占位文字';

	/// zh: '不含媒体'
	String get mediaNone => '不含媒体';

	/// zh: '排版'
	String get sectionLayout => '排版';

	/// zh: '字体'
	String get font => '字体';

	/// zh: '中文字体'
	String get eastAsiaFont => '中文字体';

	/// zh: '西文字体'
	String get asciiFont => '西文字体';

	/// zh: '还没有选择字体'
	String get noFontSelected => '还没有选择字体';

	/// zh: '字号'
	String get fontSize => '字号';

	/// zh: '{size} pt'
	String fontSizeValue({required Object size}) => '${size} pt';

	/// zh: '行距'
	String get lineSpacing => '行距';

	/// zh: '{value} 倍'
	String lineSpacingValue({required Object value}) => '${value} 倍';

	/// zh: '首行缩进两字符'
	String get firstLineIndent => '首行缩进两字符';

	/// zh: '纸张'
	String get paper => '纸张';

	/// zh: '填写字体名，如「宋体」「Georgia」。'
	String get fontNameHint => '填写字体名，如「宋体」「Georgia」。';

	/// zh: '字体名不能为空'
	String get fontNameEmpty => '字体名不能为空';

	/// zh: '这个范围里没有日记'
	String get scopeEmpty => '这个范围里没有日记';

	/// zh: '已取消导出'
	String get cancelled => '已取消导出';

	/// zh: '请先选择一个字体'
	String get pickFontFirst => '请先选择一个字体';

	/// zh: '导出 {count} 篇'
	String runButton({required Object count}) => '导出 ${count} 篇';

	/// zh: '导出完成，但有几处没带上'
	String get partialTitle => '导出完成，但有几处没带上';

	/// zh: '{count} 个媒体文件找不到，已跳过'
	String skippedMedia({required Object count}) => '${count} 个媒体文件找不到，已跳过';

	/// zh: '有 {count} 种内容这个版本还导不出：{types}'
	String unsupportedNodes({required Object count, required Object types}) => '有 ${count} 种内容这个版本还导不出：${types}';

	/// zh: '全部日记'
	String get scopeAll => '全部日记';

	/// zh: '按分类'
	String get scopeByCategory => '按分类';

	/// zh: '按时间'
	String get scopeByDate => '按时间';

	/// zh: '手动挑选'
	String get scopePicked => '手动挑选';

	/// zh: '已选 {count} 篇'
	String scopePickedLabel({required Object count}) => '已选 ${count} 篇';

	/// zh: '时间区间'
	String get dateRange => '时间区间';

	/// zh: '点击选择'
	String get tapToPick => '点击选择';

	/// zh: '{from} 至 {to}'
	String dateRangeValue({required Object from, required Object to}) => '${from} 至 ${to}';

	/// zh: '全选'
	String get selectAll => '全选';

	/// zh: '还没有选择'
	String get nothingSelected => '还没有选择';

	/// zh: '确定'
	String get confirm => '确定';

	/// zh: '未分类'
	String get uncategorized => '未分类';

	/// zh: '已删除分类'
	String get deletedCategory => '已删除分类';

	/// zh: 'PDF 字体'
	String get pdfFontPageTitle => 'PDF 字体';

	/// zh: '已导入的字体'
	String get importedFonts => '已导入的字体';

	/// zh: '导入字体'
	String get importFont => '导入字体';

	/// zh: '正在导入…'
	String get importingFont => '正在导入…';

	/// zh: '导入失败：{error}'
	String importFailed({required Object error}) => '导入失败：${error}';

	/// zh: '读不出字体名，文件可能已损坏'
	String get fontNameUnreadable => '读不出字体名，文件可能已损坏';

	/// zh: '还没有可用于 PDF 的字体'
	String get noPdfFontTitle => '还没有可用于 PDF 的字体';

	/// zh: '导入一个 .ttf 字体后可在此选择。'
	String get noPdfFontMessage => '导入一个 .ttf 字体后可在此选择。';

	/// zh: '正在转换 {done}/{total}'
	String progressConverting({required Object done, required Object total}) => '正在转换 ${done}/${total}';

	/// zh: '正在排版…'
	String get progressWriting => '正在排版…';

	/// zh: '正在排版 {done}/{total}'
	String progressWritingCount({required Object done, required Object total}) => '正在排版 ${done}/${total}';

	/// zh: '正在生成文件…'
	String get progressSerializing => '正在生成文件…';

	/// zh: '视频'
	String get mediaVideo => '视频';

	/// zh: '音频'
	String get mediaAudio => '音频';

	/// zh: '附件'
	String get mediaAttachment => '附件';

	/// zh: '图片'
	String get formatImage => '图片';

	/// zh: '导出为图片'
	String get titleImage => '导出为图片';

	/// zh: '图片'
	String get sectionImage => '图片';

	/// zh: '包含位置'
	String get includePosition => '包含位置';

	/// zh: '默认关闭 —— 导出的文件是要发给别人的'
	String get includePositionSubtitle => '默认关闭 —— 导出的文件是要发给别人的';

	/// zh: '明暗'
	String get imageBrightness => '明暗';

	/// zh: '跟随应用'
	String get imageBrightnessSystem => '跟随应用';

	/// zh: '浅色'
	String get imageBrightnessLight => '浅色';

	/// zh: '深色'
	String get imageBrightnessDark => '深色';

	/// zh: '尺寸与清晰度'
	String get imageSize => '尺寸与清晰度';

	/// zh: '{width} dp · {scale}×（输出宽 {pixels} px）'
	String imageSizeValue({required Object width, required Object scale, required Object pixels}) => '${width} dp · ${scale}×（输出宽 ${pixels} px）';

	/// zh: '显示 Moodiary 标识'
	String get imageWatermark => '显示 Moodiary 标识';

	/// zh: '合并成一张长图'
	String get imageMerge => '合并成一张长图';

	/// zh: '关闭则每篇一张，超过 9 张打包 zip'
	String get imageMergeSubtitle => '关闭则每篇一张，超过 9 张打包 zip';

	/// zh: '预览样张'
	String get previewSample => '预览样张';

	/// zh: '从 Markdown 导入'
	String get importMarkdown => '从 Markdown 导入';

	/// zh: 'zip 包或单个 .md 文件'
	String get importMarkdownSubtitle => 'zip 包或单个 .md 文件';

	/// zh: '从 Markdown 导入'
	String get importTitle => '从 Markdown 导入';

	/// zh: '文件'
	String get importSectionFile => '文件';

	/// zh: '选择文件'
	String get importPickFile => '选择文件';

	/// zh: '还没有选择'
	String get importNoFile => '还没有选择';

	/// zh: '正在读取…'
	String get importScanning => '正在读取…';

	/// zh: '{count} 篇'
	String importDetected({required Object count}) => '${count} 篇';

	/// zh: '格式说明'
	String get importSpec => '格式说明';

	/// zh: 'zip 顶层的每个 .md 文件是一篇日记；也可以直接选一个 .md 文件。'
	String get importSpecEntries => 'zip 顶层的每个 .md 文件是一篇日记；也可以直接选一个 .md 文件。';

	/// zh: '图片、视频、音频放在 assets/ 目录（可再分子目录），正文里用相对路径引用。'
	String get importSpecAssets => '图片、视频、音频放在 assets/ 目录（可再分子目录），正文里用相对路径引用。';

	/// zh: '文件开头可选 front matter，记录标题、时间、心情、分类、标签、天气、位置。没有时标题取正文的第一个一级标题或文件名，时间取文件名开头的日期。'
	String get importSpecFrontMatter => '文件开头可选 front matter，记录标题、时间、心情、分类、标签、天气、位置。没有时标题取正文的第一个一级标题或文件名，时间取文件名开头的日期。';

	/// zh: '本应用「不合并」导出的 Markdown 可以直接导回；合并成一个文件的不支持。'
	String get importSpecRoundTrip => '本应用「不合并」导出的 Markdown 可以直接导回；合并成一个文件的不支持。';

	/// zh: '日记.zip ├── 2026-09-06-晴天.md ├── 2026-09-07-散步.md └── assets/ ├── image/a.jpg └── video/b.mp4 2026-09-06-晴天.md --- title: "晴天" time: 2026-09-06T10:30:00+08:00 mood: good category: "生活" tags: ["周末"] --- 今天出门走了走。 ![](assets/image/a.jpg)'
	String get importSpecExample => '日记.zip\n├── 2026-09-06-晴天.md\n├── 2026-09-07-散步.md\n└── assets/\n    ├── image/a.jpg\n    └── video/b.mp4\n\n2026-09-06-晴天.md\n---\ntitle: "晴天"\ntime: 2026-09-06T10:30:00+08:00\nmood: good\ncategory: "生活"\ntags: ["周末"]\n---\n\n今天出门走了走。\n![](assets/image/a.jpg)';

	/// zh: '导入 {count} 篇'
	String importRunButton({required Object count}) => '导入 ${count} 篇';

	/// zh: '正在导入 {done}/{total}'
	String importProgress({required Object done, required Object total}) => '正在导入 ${done}/${total}';

	/// zh: '日记 {diary} 篇 / 新建分类 {category} 个 / 新建地点 {place} 个'
	String importSummary({required Object diary, required Object category, required Object place}) => '日记 ${diary} 篇 / 新建分类 ${category} 个 / 新建地点 ${place} 个';

	/// zh: '{base}，跳过 {skipped} 篇（已存在）'
	String importSummarySkipped({required Object base, required Object skipped}) => '${base}，跳过 ${skipped} 篇（已存在）';

	/// zh: '{base}，失败 {failed} 篇'
	String importSummaryFailed({required Object base, required Object failed}) => '${base}，失败 ${failed} 篇';

	/// zh: '导入完成：{summary}'
	String importDone({required Object summary}) => '导入完成：${summary}';

	/// zh: '导入未全部成功：{summary}'
	String importPartial({required Object summary}) => '导入未全部成功：${summary}';

	/// zh: '导入已停止（未完成）：{summary}'
	String importStopped({required Object summary}) => '导入已停止（未完成）：${summary}';

	/// zh: '导入失败：{error}'
	String importRunFailed({required Object error}) => '导入失败：${error}';

	/// zh: '包里没有找到 .md 文件'
	String get importEmpty => '包里没有找到 .md 文件';

	/// zh: '{count} 个媒体文件无法导入（缺失或无法读取），已按普通链接保留'
	String importMissingMedia({required Object count}) => '${count} 个媒体文件无法导入（缺失或无法读取），已按普通链接保留';
}

// Path: insights
class Translations$insights$zh {
	Translations$insights$zh.internal(this._root);

	final Translations _root; // ignore: unused_field

	// Translations

	/// zh: '心情洞察'
	String get title => '心情洞察';

	/// zh: '周'
	String get week => '周';

	/// zh: '月'
	String get month => '月';

	/// zh: '年'
	String get year => '年';

	/// zh: '选择月份'
	String get selectMonth => '选择月份';

	/// zh: '选择年份'
	String get selectYear => '选择年份';

	/// zh: '选择周'
	String get selectWeek => '选择周';

	/// zh: '{year} 年'
	String pickerYear({required Object year}) => '${year} 年';

	/// zh: '{year}年'
	String yearTitle({required Object year}) => '${year}年';

	/// zh: '{start} – {end}'
	String weekTitle({required Object start, required Object end}) => '${start} – ${end}';

	/// zh: '记录天数'
	String get recordedDays => '记录天数';

	/// zh: '篇数'
	String get entries => '篇数';

	/// zh: '最好的一天'
	String get bestDay => '最好的一天';

	/// zh: '暂无心情记录'
	String get empty => '暂无心情记录';

	/// zh: '日历'
	String get calendar => '日历';

	/// zh: '趋势'
	String get trend => '趋势';

	/// zh: '分布'
	String get distribution => '分布';

	/// zh: '按星期'
	String get weekdayPattern => '按星期';

	/// zh: '查看'
	String get view => '查看';

	/// zh: '未记录'
	String get unrecorded => '未记录';

	/// zh: '今天'
	String get today => '今天';

	/// zh: '本周日记'
	String get weekDiaries => '本周日记';

	/// zh: '全年'
	String get yearPixels => '全年';

	/// zh: '每月'
	String get monthlyTrend => '每月';

	/// zh: '本月心情 · {level}'
	String monthMood({required Object level}) => '本月心情 · ${level}';

	/// zh: '心情记录更新了'
	String get noticeTitle => '心情记录更新了';

	/// zh: '{version} 新变化'
	String noticeSubtitle({required Object version}) => '${version} 新变化';

	/// zh: '心情只记录今天感觉怎么样，也可以不填'
	String get noticeCaption => '心情只记录今天感觉怎么样，也可以不填';

	/// zh: '场景改成了标签'
	String get noticeTagsTitle => '场景改成了标签';

	/// zh: '以前选过的学习、旅行等，已经加到对应日记的标签里。'
	String get noticeTagsBody => '以前选过的学习、旅行等，已经加到对应日记的标签里。';

	/// zh: '旧的心情已自动换算'
	String get noticeLevelsTitle => '旧的心情已自动换算';

	/// zh: '开心、满足等换成了相近的等级，没选过的显示为未记录。'
	String get noticeLevelsBody => '开心、满足等换成了相近的等级，没选过的显示为未记录。';

	/// zh: '新增心情洞察'
	String get noticeInsightsTitle => '新增心情洞察';

	/// zh: '在「我的」里查看心情日历和变化趋势。'
	String get noticeInsightsBody => '在「我的」里查看心情日历和变化趋势。';

	/// zh: '去看看'
	String get noticeExplore => '去看看';

	/// zh: '知道了'
	String get noticeDone => '知道了';

	/// zh: '加载失败'
	String get loadError => '加载失败';

	/// zh: '重试'
	String get retry => '重试';

	/// zh: '上一期'
	String get previousPeriod => '上一期';

	/// zh: '下一期'
	String get nextPeriod => '下一期';

	/// zh: '{count} · {percent}%'
	String countPercent({required Object count, required Object percent}) => '${count} · ${percent}%';

	/// zh: '{sign}{value}'
	String signedDelta({required Object sign, required Object value}) => '${sign}${value}';

	/// zh: '{date} · {weekday}'
	String dayHeader({required Object date, required Object weekday}) => '${date} · ${weekday}';

	/// zh: '{count} / 7'
	String recordedWeek({required Object count}) => '${count} / 7';

	/// zh: '好心情连续'
	String get streak => '好心情连续';

	/// zh: '(other) {{count} 天}'
	String streakDays({required num count}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('zh'))(count,
		other: '${count} 天',
	);

	/// zh: '{date} · {level}'
	String dayDetail({required Object date, required Object level}) => '${date} · ${level}';

	/// zh: '{start} – {end}年'
	String yearRange({required Object start, required Object end}) => '${start} – ${end}年';

	/// zh: '{start} – {end}日'
	String weekDays({required Object start, required Object end}) => '${start} – ${end}日';
}

// Path: lock
class Translations$lock$zh {
	Translations$lock$zh.internal(this._root);

	final Translations _root; // ignore: unused_field

	// Translations

	/// zh: '访问密码'
	String get title => '访问密码';

	/// zh: '启动与敏感操作时验证'
	String get subtitle => '启动与敏感操作时验证';

	/// zh: '修改访问密码'
	String get changePassword => '修改访问密码';

	/// zh: '离开即锁定'
	String get lockNow => '离开即锁定';

	/// zh: '回到应用时重新验证'
	String get lockNowSubtitle => '回到应用时重新验证';

	/// zh: '生物识别'
	String get biometric => '生物识别';

	/// zh: '代替访问密码'
	String get biometricSubtitle => '代替访问密码';

	/// zh: '访问密码已开启'
	String get turnedOn => '访问密码已开启';

	/// zh: '访问密码已关闭'
	String get turnedOff => '访问密码已关闭';

	/// zh: '访问密码已修改'
	String get passwordChanged => '访问密码已修改';

	/// zh: '设置访问密码'
	String get setPassword => '设置访问密码';

	/// zh: '再次输入'
	String get confirmPassword => '再次输入';

	/// zh: '两次不一致，请重新设置'
	String get mismatch => '两次不一致，请重新设置';

	/// zh: '保存失败，请重试'
	String get saveFailed => '保存失败，请重试';

	/// zh: '输入新密码'
	String get enterNew => '输入新密码';

	/// zh: '再次输入'
	String get confirmNew => '再次输入';

	/// zh: '输入访问密码'
	String get prompt => '输入访问密码';

	/// zh: '密码错误，还剩 {count} 次'
	String attemptsLeft({required Object count}) => '密码错误，还剩 ${count} 次';

	/// zh: '尝试过多，{seconds} 秒后重试'
	String cooldown({required Object seconds}) => '尝试过多，${seconds} 秒后重试';

	/// zh: '验证身份'
	String get biometricTitle => '验证身份';

	/// zh: '使用生物识别继续'
	String get biometricReason => '使用生物识别继续';

	/// zh: '使用密码'
	String get biometricUsePasscode => '使用密码';

	/// zh: '需要验证身份'
	String get authSubtitle => '需要验证身份';

	/// zh: '修改加密密码'
	String get actionSyncKeyChange => '修改加密密码';

	/// zh: '关闭加密'
	String get actionSyncKeyDisable => '关闭加密';

	/// zh: '重置云端'
	String get actionSyncCloudReset => '重置云端';

	/// zh: '关闭访问密码'
	String get actionPasscodeDisable => '关闭访问密码';

	/// zh: '修改访问密码'
	String get actionPasscodeChange => '修改访问密码';

	/// zh: '导出数据'
	String get actionDataExport => '导出数据';

	/// zh: '开启生物识别'
	String get actionBiometricEnable => '开启生物识别';

	/// zh: '局域网发送'
	String get actionLanSend => '局域网发送';

	/// zh: '修改同步配置'
	String get actionSyncConfig => '修改同步配置';
}

// Path: media
class Translations$media$zh {
	Translations$media$zh.internal(this._root);

	final Translations _root; // ignore: unused_field

	// Translations

	/// zh: '媒体库'
	String get title => '媒体库';

	/// zh: '图片'
	String get typeImage => '图片';

	/// zh: '附件'
	String get typeFile => '附件';

	/// zh: '这里还没有媒体'
	String get empty => '这里还没有媒体';

	/// zh: '重命名'
	String get rename => '重命名';

	/// zh: '(other) {{count} 张照片}'
	String imageCount({required num count}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('zh'))(count,
		other: '${count} 张照片',
	);

	/// zh: '(other) {{count} 段音频}'
	String audioCount({required num count}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('zh'))(count,
		other: '${count} 段音频',
	);

	/// zh: '(other) {{count} 段视频}'
	String videoCount({required num count}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('zh'))(count,
		other: '${count} 段视频',
	);

	/// zh: '(other) {{count} 个附件}'
	String fileCount({required num count}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('zh'))(count,
		other: '${count} 个附件',
	);
}

// Path: month
class Translations$month$zh {
	Translations$month$zh.internal(this._root);

	final Translations _root; // ignore: unused_field

	// Translations

	/// zh: '月度记录'
	String get title => '月度记录';

	/// zh: '记录正文'
	String get record => '记录正文';

	/// zh: '追加记录'
	String get append => '追加记录';

	/// zh: '本月总结'
	String get summary => '本月总结';

	/// zh: '本月还没有总结，删除后可恢复同一份总结。'
	String get summaryEmpty => '本月还没有总结，删除后可恢复同一份总结。';

	/// zh: '新月度记录仅保存在此手机，尚未接入 WebDAV 和完整备份。'
	String get localOnly => '新月度记录仅保存在此手机，尚未接入 WebDAV 和完整备份。';

	/// zh: '已保存到手机，尚未云同步'
	String get savedLocal => '已保存到手机，尚未云同步';

	/// zh: '归档日期以此处所选日期为准；时间按手机当前时区显示。仅修改正文不会改变原事件时间。'
	String get timezone => '归档日期以此处所选日期为准；时间按手机当前时区显示。仅修改正文不会改变原事件时间。';

	/// zh: '搜索本月正文'
	String get search => '搜索本月正文';

	/// zh: '查看旧版记录（{count} 条，尚未迁移）'
	String legacy({required Object count}) => '查看旧版记录（${count} 条，尚未迁移）';

	/// zh: '刷新'
	String get refresh => '刷新';

	/// zh: '阅读尺度'
	String get readingScale => '阅读尺度';

	/// zh: '月度阅读'
	String get monthView => '月度阅读';

	/// zh: '只读查阅已提交内容'
	String get readCommitted => '只读查阅已提交内容';

	/// zh: '这里只显示本机已提交的内容。原稿仍在编辑器中，查阅不会确认或重试提交。'
	String get committedHint => '这里只显示本机已提交的内容。原稿仍在编辑器中，查阅不会确认或重试提交。';

	/// zh: '日期导航'
	String get dayIndex => '日期导航';

	/// zh: '季度阅读'
	String get quarterView => '季度阅读';

	/// zh: '年度阅读'
	String get yearView => '年度阅读';

	/// zh: '该分组没有记录'
	String get periodEmpty => '该分组没有记录';

	/// zh: '打开月度原文'
	String get openOriginalMonth => '打开月度原文';

	/// zh: '选择月份'
	String get pickMonth => '选择月份';

	/// zh: '当前月份没有匹配的记录。'
	String get empty => '当前月份没有匹配的记录。';

	/// zh: '再显示 50 条'
	String get loadMore => '再显示 50 条';

	/// zh: '读取或格式校验失败，缓存仅供查看。重新验证成功后才能编辑。'
	String get readOnly => '读取或格式校验失败，缓存仅供查看。重新验证成功后才能编辑。';

	/// zh: '查看本月原文（只读）'
	String get recoveryBrowse => '查看本月原文（只读）';

	/// zh: '只读恢复'
	String get recoveryTitle => '只读恢复';

	/// zh: '此处是打开时本月原文的只读快照，包括回收站内容。其他操作可能改变记录；返回并重新打开可读取最新内容。'
	String get recoveryNotice => '此处是打开时本月原文的只读快照，包括回收站内容。其他操作可能改变记录；返回并重新打开可读取最新内容。';

	/// zh: '记录'
	String get recoveryEntry => '记录';

	/// zh: '本月没有可读取的原文。'
	String get recoveryEmpty => '本月没有可读取的原文。';

	/// zh: '无法读取本月原文，请稍后重试。'
	String get recoveryFailed => '无法读取本月原文，请稍后重试。';

	/// zh: '未取得编辑器确认的可保存正文，或正文包含当前不支持的格式。草稿仍留在编辑器中，请重试；可复制 JSON 留存。'
	String get snapshotFailed => '未取得编辑器确认的可保存正文，或正文包含当前不支持的格式。草稿仍留在编辑器中，请重试；可复制 JSON 留存。';

	/// zh: '记录正文不能为空。'
	String get emptyBody => '记录正文不能为空。';

	/// zh: '此块已在别处修改、删除或存在总结身份冲突。未覆盖任何新版本。请复制草稿，退出后刷新并重新编辑。'
	String get conflict => '此块已在别处修改、删除或存在总结身份冲突。未覆盖任何新版本。请复制草稿，退出后刷新并重新编辑。';

	/// zh: '主题已删除或类型已改变。未向该主题保存新版本，请复制草稿。'
	String get topicUnavailable => '主题已删除或类型已改变。未向该主题保存新版本，请复制草稿。';

	/// zh: '保存结果未确认。正文和请求已锁定，请使用同一请求重试，不要重新创建一条。'
	String get uncertain => '保存结果未确认。正文和请求已锁定，请使用同一请求重试，不要重新创建一条。';

	/// zh: '重试同一请求'
	String get retrySame => '重试同一请求';

	/// zh: '复制草稿 JSON'
	String get copyDraft => '复制草稿 JSON';

	/// zh: '退出当前草稿？'
	String get leaveTitle => '退出当前草稿？';

	/// zh: '退出将丢弃未保存的修改。需要保留时，请先取消并复制草稿 JSON。'
	String get leaveMessage => '退出将丢弃未保存的修改。需要保留时，请先取消并复制草稿 JSON。';

	/// zh: '请求可能已经保存，退出不会撤销它。建议先取消并重试同一请求，或复制草稿 JSON 后检查原记录。'
	String get leaveUncertain => '请求可能已经保存，退出不会撤销它。建议先取消并重试同一请求，或复制草稿 JSON 后检查原记录。';

	/// zh: '继续留在此页'
	String get keepEditing => '继续留在此页';

	/// zh: '确认退出'
	String get discard => '确认退出';

	/// zh: '历史版本'
	String get revisionHistory => '历史版本';

	/// zh: '按记录月份查找'
	String get revisionMonth => '按记录月份查找';

	/// zh: '查看此条目的全部版本'
	String get revisionBlock => '查看此条目的全部版本';

	/// zh: '此条目的历史版本'
	String get revisionBlockTitle => '此条目的历史版本';

	/// zh: '刚才查看的版本'
	String get revisionOrigin => '刚才查看的版本';

	/// zh: '本页显示本机原生追加及月度总结的已保存修订。旧格式追加无可浏览的修订历史。'
	String get revisionScope => '本页显示本机原生追加及月度总结的已保存修订。旧格式追加无可浏览的修订历史。';

	/// zh: '暂无已保存的修订。'
	String get revisionEmpty => '暂无已保存的修订。';

	/// zh: '加载更早版本'
	String get revisionLoadMore => '加载更早版本';

	/// zh: '当前版本'
	String get revisionCurrent => '当前版本';

	/// zh: '保存时间未知'
	String get revisionTimeUnknown => '保存时间未知';

	/// zh: '纯文本预览，格式和附件可能未显示。'
	String get revisionPreviewScope => '纯文本预览，格式和附件可能未显示。';

	/// zh: '删除影响检查'
	String get impactTitle => '删除影响检查';

	/// zh: '关联日期（含回收站）'
	String get impactDays => '关联日期（含回收站）';

	/// zh: '仍有效的追加'
	String get impactActiveAppends => '仍有效的追加';

	/// zh: '关联月度总结（含回收站）'
	String get impactSummaries => '关联月度总结（含回收站）';

	/// zh: '本机原生历史修订'
	String get impactHistory => '本机原生历史修订';

	/// zh: '关联回收站项目'
	String get impactTrashedItems => '关联回收站项目';

	/// zh: '影响范围未知，请重试。'
	String get impactUnknown => '影响范围未知，请重试。';

	/// zh: '移入回收站'
	String get impactRecycleTitle => '移入回收站';

	/// zh: '父记录会从日常浏览中隐藏，原追加和历史仍可保留。'
	String get impactRecycleHint => '父记录会从日常浏览中隐藏，原追加和历史仍可保留。';

	/// zh: '永久删除'
	String get impactPermanentTitle => '永久删除';

	/// zh: '会影响父记录、关联日期和追加，包括回收站内的关联项目。'
	String get impactPermanentHint => '会影响父记录、关联日期和追加，包括回收站内的关联项目。';

	/// zh: '附件依赖、备份和同步状态尚未验证。'
	String get impactUnverified => '附件依赖、备份和同步状态尚未验证。';

	/// zh: '隐藏条目时间'
	String get hideEntryTimes => '隐藏条目时间';

	/// zh: '显示条目时间'
	String get showEntryTimes => '显示条目时间';

	/// zh: '移入回收站'
	String get trashDayAction => '移入回收站';

	/// zh: '将当天追加移入回收站？'
	String get trashDayTitle => '将当天追加移入回收站？';

	/// zh: '{day} 的全部 {count} 条追加将移入回收站，包括当前搜索未显示的条目。'
	String trashDayConfirm({required Object day, required Object count}) => '${day} 的全部 ${count} 条追加将移入回收站，包括当前搜索未显示的条目。';

	/// zh: '将 {day} 的 {nativeCount} 条原生追加和 {legacyCount} 条旧格式追加移入回收站。范围包括当前搜索未显示的条目。'
	String trashMixedDayConfirm({required Object day, required Object nativeCount, required Object legacyCount}) => '将 ${day} 的 ${nativeCount} 条原生追加和 ${legacyCount} 条旧格式追加移入回收站。范围包括当前搜索未显示的条目。';

	/// zh: '将 {day} 的 {count} 条旧格式追加移入回收站。'
	String trashLegacyDayConfirm({required Object day, required Object count}) => '将 ${day} 的 ${count} 条旧格式追加移入回收站。';

	/// zh: '已将 {count} 条追加移入回收站。'
	String trashDayDone({required Object count}) => '已将 ${count} 条追加移入回收站。';

	/// zh: '当天记录已有变化，请核对后重试。'
	String get trashDayChanged => '当天记录已有变化，请核对后重试。';

	/// zh: '所属长期记录已不可用。'
	String get trashDayTopicUnavailable => '所属长期记录已不可用。';

	/// zh: '未能移入回收站，请刷新核对记录。'
	String get trashDayFailed => '未能移入回收站，请刷新核对记录。';

	/// zh: '将此块移入回收站'
	String get deleteTitle => '将此块移入回收站';

	/// zh: '二级标题'
	String get heading => '二级标题';

	/// zh: '普通段落'
	String get paragraph => '普通段落';

	/// zh: '{title} · {day}'
	String dayTitle({required Object title, required Object day}) => '${title} · ${day}';

	/// zh: '共 {count} 条记录'
	String dayCount({required Object count}) => '共 ${count} 条记录';

	/// zh: '打开当天时间线'
	String get openDay => '打开当天时间线';

	/// zh: '选择归档日期'
	String get pickDay => '选择归档日期';

	/// zh: '搜索当天正文'
	String get searchDay => '搜索当天正文';

	/// zh: '无法读取长期记录草稿，未打开编辑器。草稿仍保留，请稍后重试。'
	String get draftLoadFailed => '无法读取长期记录草稿，未打开编辑器。草稿仍保留，请稍后重试。';

	/// zh: '存在未提交内容。可以保留到本机草稿并返回，或继续编辑。'
	String get retainDraftMessage => '存在未提交内容。可以保留到本机草稿并返回，或继续编辑。';

	/// zh: '保存结果尚未确认。保留草稿会同时保留原请求，重新打开后只能重试同一请求，不会自动新增另一条。'
	String get retainUncertain => '保存结果尚未确认。保留草稿会同时保留原请求，重新打开后只能重试同一请求，不会自动新增另一条。';

	/// zh: '保留草稿并返回'
	String get retainAndLeave => '保留草稿并返回';

	/// zh: '未能保留草稿或取得编辑器确认，当前内容仍在此页。请重试或复制草稿后再离开。'
	String get draftSaveFailed => '未能保留草稿或取得编辑器确认，当前内容仍在此页。请重试或复制草稿后再离开。';

	/// zh: '刚追加的记录不符合当前搜索条件，暂时显示以便定位。'
	String get locatedOutsideFilter => '刚追加的记录不符合当前搜索条件，暂时显示以便定位。';

	/// zh: '记录已保存，但暂时无法定位，请刷新或搜索查看。'
	String get locateFailed => '记录已保存，但暂时无法定位，请刷新或搜索查看。';

	/// zh: '待提交草稿'
	String get pendingDrafts => '待提交草稿';

	/// zh: '无法读取待提交草稿，请重试。已有草稿不会被删除。'
	String get draftListFailed => '无法读取待提交草稿，请重试。已有草稿不会被删除。';

	/// zh: '无文字的草稿'
	String get emptyDraft => '无文字的草稿';

	/// zh: '{day} · 已保存在本机，尚未正式追加'
	String pendingDraftLocal({required Object day}) => '${day} · 已保存在本机，尚未正式追加';

	/// zh: '{day} · 提交结果待确认，打开后可重试原请求'
	String pendingDraftUncertain({required Object day}) => '${day} · 提交结果待确认，打开后可重试原请求';

	/// zh: '草稿未能确认保存，请重试；当前内容仍在编辑器中。'
	String get draftAutosaveFailed => '草稿未能确认保存，请重试；当前内容仍在编辑器中。';

	/// zh: '正在保存本机草稿…'
	String get draftAutosaving => '正在保存本机草稿…';

	/// zh: '草稿有修改，等待保存到本机。'
	String get draftAutosavePending => '草稿有修改，等待保存到本机。';

	/// zh: '最近一次草稿内容已保存到本机，尚未正式追加。'
	String get draftAutosaved => '最近一次草稿内容已保存到本机，尚未正式追加。';
}

// Path: picker
class Translations$picker$zh {
	Translations$picker$zh.internal(this._root);

	final Translations _root; // ignore: unused_field

	// Translations

	/// zh: '最近'
	String get recentAlbum => '最近';

	/// zh: '完成'
	String get done => '完成';

	/// zh: '完成 {count}/{max}'
	String doneCount({required Object count, required Object max}) => '完成 ${count}/${max}';

	/// zh: '你只允许应用访问部分照片和视频'
	String get limitedTip => '你只允许应用访问部分照片和视频';

	/// zh: '管理'
	String get limitedManage => '管理';

	/// zh: '暂无可访问的照片，请点「管理」选择允许访问的照片'
	String get limitedEmptyImages => '暂无可访问的照片，请点「管理」选择允许访问的照片';

	/// zh: '暂无可访问的视频，请点「管理」选择允许访问的视频'
	String get limitedEmptyVideos => '暂无可访问的视频，请点「管理」选择允许访问的视频';

	/// zh: '请前往设置中开启相册权限'
	String get permissionDenied => '请前往设置中开启相册权限';

	/// zh: '选择'
	String get a11ySelect => '选择';

	/// zh: '取消选择'
	String get a11yUnselect => '取消选择';

	/// zh: '拍摄'
	String get capture => '拍摄';

	/// zh: '录像'
	String get record => '录像';

	/// zh: '拍摄失败'
	String get captureFailed => '拍摄失败';
}

// Path: share
class Translations$share$zh {
	Translations$share$zh.internal(this._root);

	final Translations _root; // ignore: unused_field

	// Translations

	/// zh: '分享这篇日记'
	String get sheetTitle => '分享这篇日记';

	/// zh: '导出为图片或文档，范围只有这一篇'
	String get sheetSubtitle => '导出为图片或文档，范围只有这一篇';

	/// zh: '图片'
	String get optionImage => '图片';

	/// zh: '长图 · 可存相册'
	String get optionImageSubtitle => '长图 · 可存相册';

	/// zh: '纯文本 + 素材'
	String get optionMarkdownSubtitle => '纯文本 + 素材';

	/// zh: '可继续编辑'
	String get optionDocxSubtitle => '可继续编辑';

	/// zh: '排版固定'
	String get optionPdfSubtitle => '排版固定';

	/// zh: '排版固定 · 需先选字体'
	String get optionPdfNeedFont => '排版固定 · 需先选字体';

	/// zh: '图片预览'
	String get previewTitle => '图片预览';

	/// zh: '样张 · 第一篇'
	String get previewSampleTitle => '样张 · 第一篇';

	/// zh: '正在生成…'
	String get rendering => '正在生成…';

	/// zh: '生成失败：{error}'
	String renderFailed({required Object error}) => '生成失败：${error}';

	/// zh: '没有可分享的日记'
	String get empty => '没有可分享的日记';

	/// zh: '保存到相册'
	String get saveToAlbum => '保存到相册';

	/// zh: '分享'
	String get share => '分享';

	/// zh: '已保存到相册'
	String get savedToAlbum => '已保存到相册';

	/// zh: '已保存 {count} 张到相册'
	String savedToAlbumCount({required Object count}) => '已保存 ${count} 张到相册';

	/// zh: '保存失败，检查相册权限'
	String get saveToAlbumFailed => '保存失败，检查相册权限';

	/// zh: '来自 Moodiary 的分享'
	String get subject => '来自 Moodiary 的分享';

	/// zh: '正在生成 {format}…'
	String generating({required Object format}) => '正在生成 ${format}…';
}

// Path: storage
class Translations$storage$zh {
	Translations$storage$zh.internal(this._root);

	final Translations _root; // ignore: unused_field

	// Translations

	/// zh: '存储空间'
	String get title => '存储空间';

	/// zh: '已用空间'
	String get used => '已用空间';

	/// zh: '可释放'
	String get reclaimable => '可释放';

	/// zh: 'AI 模型'
	String get model => 'AI 模型';

	/// zh: '媒体'
	String get media => '媒体';

	/// zh: '缓存'
	String get cache => '缓存';

	/// zh: '日记数据'
	String get database => '日记数据';

	/// zh: '其他'
	String get other => '其他';

	/// zh: '字体'
	String get font => '字体';

	/// zh: '附件'
	String get file => '附件';

	/// zh: '建议清理'
	String get recommended => '建议清理';

	/// zh: '谨慎清理'
	String get careful => '谨慎清理';

	/// zh: '旧版心情建议模型'
	String get retiredMood => '旧版心情建议模型';

	/// zh: '已不再使用'
	String get noLongerUsed => '已不再使用';

	/// zh: '不再使用的模型'
	String get unusedModel => '不再使用的模型';

	/// zh: '未完成的下载'
	String get partial => '未完成的下载';

	/// zh: '未使用的媒体'
	String get unusedMedia => '未使用的媒体';

	/// zh: '旧版数据库备份'
	String get legacy => '旧版数据库备份';

	/// zh: '删除后无法恢复'
	String get irreversible => '删除后无法恢复';

	/// zh: '统计中'
	String get counting => '统计中';

	/// zh: '正在统计 · {area}'
	String scanning({required Object area}) => '正在统计 · ${area}';

	/// zh: '{count} 个文件'
	String fileCount({required Object count}) => '${count} 个文件';

	/// zh: '统计完成'
	String get complete => '统计完成';

	/// zh: '可清理 {size}'
	String cleanable({required Object size}) => '可清理 ${size}';

	/// zh: '清理 {size}'
	String clean({required Object size}) => '清理 ${size}';

	/// zh: '未选择'
	String get nothingSelected => '未选择';

	/// zh: '无需清理'
	String get allClean => '无需清理';

	/// zh: '已释放 {size}'
	String freed({required Object size}) => '已释放 ${size}';

	/// zh: '清理 {count} 项？'
	String confirmTitle({required Object count}) => '清理 ${count} 项？';

	/// zh: '合计'
	String get total => '合计';

	/// zh: '{names}删除后无法恢复'
	String warning({required Object names}) => '${names}删除后无法恢复';

	/// zh: '取消'
	String get cancel => '取消';

	/// zh: '清理'
	String get confirm => '清理';

	/// zh: '同步中'
	String get syncing => '同步中';

	/// zh: '统计失败'
	String get failed => '统计失败';

	/// zh: '重试'
	String get retry => '重试';

	/// zh: '清理失败，请重试'
	String get cleanFailed => '清理失败，请重试';

	/// zh: '、'
	String get listSeparator => '、';
}

// Path: sync
class Translations$sync$zh {
	Translations$sync$zh.internal(this._root);

	final Translations _root; // ignore: unused_field

	// Translations

	/// zh: 'WebDAV 连接设置'
	String get webdavConnectionSettings => 'WebDAV 连接设置';

	/// zh: '坚果云 / WebDAV'
	String get webdavService => '坚果云 / WebDAV';

	/// zh: '连接尚未测试'
	String get webdavUntested => '连接尚未测试';

	/// zh: '已验证目录可读取'
	String get webdavReadAccessConfirmed => '已验证目录可读取';

	/// zh: '无法读取 WebDAV 目录，请检查地址和应用专用密码。'
	String get webdavProbeFailed => '无法读取 WebDAV 目录，请检查地址和应用专用密码。';

	/// zh: '未能读取 WebDAV 清单'
	String get webdavCheckFailed => '未能读取 WebDAV 清单';

	/// zh: '网络连接失败，同步尚未开始。请检查网络，应用不会自动重试。'
	String get webdavCheckNetwork => '网络连接失败，同步尚未开始。请检查网络，应用不会自动重试。';

	/// zh: '重新检查并同步'
	String get webdavCheckRetry => '重新检查并同步';

	/// zh: '应用专用密码'
	String get webdavAppPassword => '应用专用密码';

	/// zh: '坚果云请使用应用专用密码'
	String get webdavAppPasswordHint => '坚果云请使用应用专用密码';

	/// zh: '请使用坚果云官方 HTTPS /dav/ 地址'
	String get webdavOfficialEndpoint => '请使用坚果云官方 HTTPS /dav/ 地址';

	/// zh: '连接测试仅支持 HTTPS'
	String get webdavTestHttpsOnly => '连接测试仅支持 HTTPS';

	/// zh: '保存配置'
	String get webdavSaveConfiguration => '保存配置';

	/// zh: '无法确认配置已保存，请重试或返回后检查。'
	String get webdavSaveFailed => '无法确认配置已保存，请重试或返回后检查。';

	/// zh: '高级设置'
	String get webdavAdvanced => '高级设置';

	/// zh: '状态总览'
	String get overviewTitle => '状态总览';

	/// zh: '正在读取配置'
	String get overviewChecking => '正在读取配置';

	/// zh: '无法读取配置'
	String get overviewConfigurationUnknown => '无法读取配置';

	/// zh: '最近同步结果'
	String get overviewLastResult => '最近同步结果';

	/// zh: '当前连接暂无已知结果'
	String get overviewNoCurrentResult => '当前连接暂无已知结果';

	/// zh: '同步已停止'
	String get overviewStopped => '同步已停止';

	/// zh: '本机记录的最近成功：{time}'
	String overviewDeviceLastSuccess({required Object time}) => '本机记录的最近成功：${time}';

	/// zh: '备份验证'
	String get overviewBackupVerification => '备份验证';

	/// zh: '尚无已验证的恢复结果'
	String get overviewBackupUnverified => '尚无已验证的恢复结果';

	/// zh: '备份与恢复'
	String get backupRestoreSection => '备份与恢复';

	/// zh: '日记备份工具'
	String get diaryBackupTools => '日记备份工具';

	/// zh: '现有归档覆盖日记和媒体。笔记、待办等完整备份待接入。'
	String get diaryBackupToolsScope => '现有归档覆盖日记和媒体。笔记、待办等完整备份待接入。';

	/// zh: 'WebDAV'
	String get backupSyncWebdav => 'WebDAV';

	/// zh: '未配置'
	String get backupSyncWebdavNoOption => '未配置';

	/// zh: '已配置'
	String get backupSyncWebdavOption => '已配置';

	/// zh: '服务器地址'
	String get webdavOptionServer => '服务器地址';

	/// zh: '用户名'
	String get webdavOptionUsername => '用户名';

	/// zh: '密码'
	String get webdavOptionPassword => '密码';

	/// zh: 'S3 / MinIO'
	String get backupSyncS3 => 'S3 / MinIO';

	/// zh: 'Endpoint'
	String get s3OptionEndpoint => 'Endpoint';

	/// zh: 'Region'
	String get s3OptionRegion => 'Region';

	/// zh: 'Bucket'
	String get s3OptionBucket => 'Bucket';

	/// zh: 'Access Key'
	String get s3OptionAccessKey => 'Access Key';

	/// zh: 'Secret Key'
	String get s3OptionSecretKey => 'Secret Key';

	/// zh: '使用 HTTPS'
	String get s3OptionUseSsl => '使用 HTTPS';

	/// zh: '连接'
	String get sectionConnection => '连接';

	/// zh: '凭证'
	String get sectionCredentials => '凭证';

	/// zh: '选项'
	String get sectionOptions => '选项';

	/// zh: '清除配置'
	String get configClear => '清除配置';

	/// zh: '清除配置？'
	String get configClearConfirmTitle => '清除配置？';

	/// zh: '清除后将停止与该后端同步，本地日记不受影响。'
	String get configClearConfirmMessage => '清除后将停止与该后端同步，本地日记不受影响。';

	/// zh: '已清除配置'
	String get configCleared => '已清除配置';

	/// zh: '{field: String}不能为空'
	String fieldRequired({required String field}) => '${field}不能为空';

	/// zh: '可留空'
	String get fieldOptional => '可留空';

	/// zh: '地址格式不正确'
	String get fieldInvalidUrl => '地址格式不正确';

	/// zh: '备份与同步'
	String get pageTitle => '备份与同步';

	/// zh: '云端同步'
	String get cloudSection => '云端同步';

	/// zh: '同步方式'
	String get method => '同步方式';

	/// zh: '{name} 配置'
	String methodConfig({required Object name}) => '${name} 配置';

	/// zh: '未配置（点击设置）'
	String get notConfiguredTap => '未配置（点击设置）';

	/// zh: '测试连接'
	String get testConnection => '测试连接';

	/// zh: '正在测试连接...'
	String get testing => '正在测试连接...';

	/// zh: '连接成功'
	String get connectOk => '连接成功';

	/// zh: '连接失败：{error}'
	String connectFailed({required Object error}) => '连接失败：${error}';

	/// zh: '请先完成配置'
	String get configureFirst => '请先完成配置';

	/// zh: '完成：{message}'
	String doneToast({required Object message}) => '完成：${message}';

	/// zh: '失败：{message}'
	String failedToast({required Object message}) => '失败：${message}';

	/// zh: '正在停止…'
	String get stopping => '正在停止…';

	/// zh: '停止同步'
	String get stop => '停止同步';

	/// zh: '等待当前条目完成后收尾'
	String get stoppingSubtitle => '等待当前条目完成后收尾';

	/// zh: '正在后台同步，点击停止'
	String get stopSubtitle => '正在后台同步，点击停止';

	/// zh: '将在当前条目完成后停止'
	String get willStop => '将在当前条目完成后停止';

	/// zh: '立即同步'
	String get syncNow => '立即同步';

	/// zh: '上次同步：{time}'
	String lastSync({required Object time}) => '上次同步：${time}';

	/// zh: '尚未同步'
	String get neverSynced => '尚未同步';

	/// zh: '同步日志'
	String get logEntry => '同步日志';

	/// zh: '按日期查看同步事件'
	String get logEntrySubtitle => '按日期查看同步事件';

	/// zh: '局域网同步'
	String get lanSection => '局域网同步';

	/// zh: '发送'
	String get lanSend => '发送';

	/// zh: '发送日记到同一 Wi-Fi 下的设备'
	String get lanSendSubtitle => '发送日记到同一 Wi-Fi 下的设备';

	/// zh: '接收'
	String get lanReceive => '接收';

	/// zh: '等待其它设备发送到本机'
	String get lanReceiveSubtitle => '等待其它设备发送到本机';

	/// zh: '加密'
	String get encryptionSection => '加密';

	/// zh: '自动同步'
	String get autoSection => '自动同步';

	/// zh: '自动同步'
	String get autoSync => '自动同步';

	/// zh: '日记变更后自动推送，并定时拉取其它设备的变更'
	String get autoSyncSubtitle => '日记变更后自动推送，并定时拉取其它设备的变更';

	/// zh: '轮询间隔'
	String get pollInterval => '轮询间隔';

	/// zh: '每隔此时间在后台拉取其它设备的变更'
	String get pollIntervalSubtitle => '每隔此时间在后台拉取其它设备的变更';

	/// zh: '每隔此时间在后台跑一次双向同步。间隔越短，与其它设备的变更同步越及时；但每次轮询都会抢占远端锁、读取清单并发起网络请求 —— 间隔过短会显著增加流量与耗电，还可能触发 WebDAV / S3 服务端限流甚至临时封禁。建议不低于 30 秒。'
	String get pollIntervalNote => '每隔此时间在后台跑一次双向同步。间隔越短，与其它设备的变更同步越及时；但每次轮询都会抢占远端锁、读取清单并发起网络请求 —— 间隔过短会显著增加流量与耗电，还可能触发 WebDAV / S3 服务端限流甚至临时封禁。建议不低于 30 秒。';

	/// zh: '网络'
	String get networkSection => '网络';

	/// zh: '并发请求数'
	String get concurrency => '并发请求数';

	/// zh: '同步时同时进行的网络请求上限，弱网或服务端限流时调小'
	String get concurrencySubtitle => '同步时同时进行的网络请求上限，弱网或服务端限流时调小';

	/// zh: '默认 8。值越大同步越快，但可能触发 WebDAV / S3 服务端限流或连接拒绝。'
	String get concurrencyNote => '默认 8。值越大同步越快，但可能触发 WebDAV / S3 服务端限流或连接拒绝。';

	/// zh: '{count} 秒'
	String seconds({required Object count}) => '${count} 秒';

	/// zh: '{count} 分钟'
	String minutes({required Object count}) => '${count} 分钟';

	/// zh: '{minutes} 分 {seconds} 秒'
	String minutesSeconds({required Object minutes, required Object seconds}) => '${minutes} 分 ${seconds} 秒';

	/// zh: '选择日期'
	String get logPickDate => '选择日期';

	/// zh: '按日期筛选'
	String get logFilterByDate => '按日期筛选';

	/// zh: '今天'
	String get logToday => '今天';

	/// zh: '（今天）'
	String get logTodaySuffix => '（今天）';

	/// zh: '清空日志'
	String get logClear => '清空日志';

	/// zh: '将删除内存中的事件流和按天滚动的所有 jsonl 文件，操作不可恢复。'
	String get logClearMessage => '将删除内存中的事件流和按天滚动的所有 jsonl 文件，操作不可恢复。';

	/// zh: '{count} 条'
	String logEventCount({required Object count}) => '${count} 条';

	/// zh: '该日期暂无同步事件'
	String get logEmpty => '该日期暂无同步事件';

	/// zh: '{kind} · {count} 条'
	String logGroupCount({required Object kind, required Object count}) => '${kind} · ${count} 条';

	/// zh: '事件详情'
	String get logDetail => '事件详情';

	/// zh: '复制'
	String get logCopy => '复制';

	/// zh: '同步开始'
	String get kindSyncStart => '同步开始';

	/// zh: '同步结束'
	String get kindSyncEnd => '同步结束';

	/// zh: '读取清单'
	String get kindManifestRead => '读取清单';

	/// zh: '写回清单'
	String get kindManifestWrite => '写回清单';

	/// zh: '上传日记'
	String get kindDiaryUpload => '上传日记';

	/// zh: '下载日记'
	String get kindDiaryDownload => '下载日记';

	/// zh: '跳过日记'
	String get kindDiarySkip => '跳过日记';

	/// zh: '推送日记删除'
	String get kindDiaryTombstonePush => '推送日记删除';

	/// zh: '同步日记删除'
	String get kindDiaryTombstonePull => '同步日记删除';

	/// zh: '上传分类'
	String get kindCategoryUpload => '上传分类';

	/// zh: '下载分类'
	String get kindCategoryDownload => '下载分类';

	/// zh: '跳过分类'
	String get kindCategorySkip => '跳过分类';

	/// zh: '推送分类删除'
	String get kindCategoryTombstonePush => '推送分类删除';

	/// zh: '同步分类删除'
	String get kindCategoryTombstonePull => '同步分类删除';

	/// zh: '地点上传'
	String get kindPlaceUpload => '地点上传';

	/// zh: '地点下载'
	String get kindPlaceDownload => '地点下载';

	/// zh: '地点跳过'
	String get kindPlaceSkip => '地点跳过';

	/// zh: '地点删除推送'
	String get kindPlaceTombstonePush => '地点删除推送';

	/// zh: '地点删除应用'
	String get kindPlaceTombstonePull => '地点删除应用';

	/// zh: '上传媒体'
	String get kindMediaUpload => '上传媒体';

	/// zh: '下载媒体'
	String get kindMediaDownload => '下载媒体';

	/// zh: '跳过媒体'
	String get kindMediaSkip => '跳过媒体';

	/// zh: '删除媒体'
	String get kindMediaDelete => '删除媒体';

	/// zh: '获取同步锁'
	String get kindLockAcquire => '获取同步锁';

	/// zh: '释放同步锁'
	String get kindLockRelease => '释放同步锁';

	/// zh: '上传密钥文件'
	String get kindKeyfileUpload => '上传密钥文件';

	/// zh: '云端密钥冲突'
	String get kindKeyConflict => '云端密钥冲突';

	/// zh: '重新加密'
	String get kindReCipher => '重新加密';

	/// zh: '错误'
	String get kindError => '错误';

	/// zh: '拉取'
	String get directionPull => '拉取';

	/// zh: '推送'
	String get directionPush => '推送';

	/// zh: '恢复'
	String get directionRestore => '恢复';

	/// zh: '重新加密'
	String get directionReCipher => '重新加密';

	/// zh: '已是最新'
	String get reasonUpToDate => '已是最新';

	/// zh: '远端有更新的编辑'
	String get reasonRemoteNewer => '远端有更新的编辑';

	/// zh: '本地有更新的编辑'
	String get reasonLocalNewer => '本地有更新的编辑';

	/// zh: '日记打开中'
	String get reasonOpenDiary => '日记打开中';

	/// zh: '本地文件缺失'
	String get reasonLocalMissing => '本地文件缺失';

	/// zh: '远端状态未知'
	String get reasonProbeFailed => '远端状态未知';

	/// zh: '远端已存在'
	String get reasonRemoteExists => '远端已存在';

	/// zh: '本地已存在'
	String get reasonLocalExists => '本地已存在';

	/// zh: '远端缺失'
	String get reasonRemoteMissing => '远端缺失';

	/// zh: '接管本机残留锁'
	String get reasonTakeover => '接管本机残留锁';

	/// zh: '清除过期锁'
	String get reasonExpiredLock => '清除过期锁';

	/// zh: '条件写已验证'
	String get reasonCasVerified => '条件写已验证';

	/// zh: '服务器不支持条件写'
	String get reasonCasUnsupported => '服务器不支持条件写';

	/// zh: '续租失败'
	String get reasonRenewFailed => '续租失败';

	/// zh: '释放失败'
	String get reasonReleaseFailed => '释放失败';

	/// zh: '远端对象格式异常'
	String get reasonDecodeFailed => '远端对象格式异常';

	/// zh: '无法识别的删除记录'
	String get reasonUnknownTombstone => '无法识别的删除记录';

	/// zh: '已停止'
	String get reasonStopped => '已停止';

	/// zh: '异常中止'
	String get reasonAborted => '异常中止';

	/// zh: '同步状态'
	String get statusTitle => '同步状态';

	/// zh: '已加密'
	String get encrypted => '已加密';

	/// zh: '未加密'
	String get notEncrypted => '未加密';

	/// zh: '同步失败'
	String get statusFailed => '同步失败';

	/// zh: '未配置同步后端'
	String get statusNoBackend => '未配置同步后端';

	/// zh: '去「备份与同步」填一个'
	String get statusNoBackendDetail => '去「备份与同步」填一个';

	/// zh: '已同步'
	String get statusSynced => '已同步';

	/// zh: '上次同步 '
	String get statusLastSync => '上次同步 ';

	/// zh: '尚未同步'
	String get statusNever => '尚未同步';

	/// zh: '日记'
	String get rowDiary => '日记';

	/// zh: '分类'
	String get rowCategory => '分类';

	/// zh: '媒体'
	String get rowMedia => '媒体';

	/// zh: '正在同步'
	String get statusRunning => '正在同步';

	/// zh: '局域网发送'
	String get lanSendTitle => '局域网发送';

	/// zh: '只发送对方缺少的内容，按最后修改时间自动合并，重复发送不会产生重复数据。'
	String get lanSendIntro => '只发送对方缺少的内容，按最后修改时间自动合并，重复发送不会产生重复数据。';

	/// zh: '附近的设备'
	String get lanNearbyDevices => '附近的设备';

	/// zh: '版本不兼容 · 对方 {version}'
	String lanPeerIncompatible({required Object version}) => '版本不兼容 · 对方 ${version}';

	/// zh: '接收方地址'
	String get lanReceiverAddress => '接收方地址';

	/// zh: '选择上方设备后自动填写'
	String get lanAddressHint => '选择上方设备后自动填写';

	/// zh: '配对码'
	String get lanPin => '配对码';

	/// zh: '输入接收页显示的 6 位数字'
	String get lanPinHint => '输入接收页显示的 6 位数字';

	/// zh: '发送'
	String get lanSendAction => '发送';

	/// zh: '请先选择接收设备'
	String get lanPickDevice => '请先选择接收设备';

	/// zh: '请输入 6 位配对码'
	String get lanNeedPin => '请输入 6 位配对码';

	/// zh: '地址格式不正确'
	String get lanBadAddress => '地址格式不正确';

	/// zh: '正在搜索，请在接收设备上打开「接收」页'
	String get lanSearching => '正在搜索，请在接收设备上打开「接收」页';

	/// zh: '正在连接…'
	String get lanConnecting => '正在连接…';

	/// zh: '正在准备数据…'
	String get lanPacking => '正在准备数据…';

	/// zh: '正在发送'
	String get lanUploading => '正在发送';

	/// zh: '等待对方保存…'
	String get lanApplying => '等待对方保存…';

	/// zh: '局域网接收'
	String get lanReceiveTitle => '局域网接收';

	/// zh: '无法启动接收：{error}'
	String lanStartFailed({required Object error}) => '无法启动接收：${error}';

	/// zh: '配对码已复制'
	String get lanPinCopied => '配对码已复制';

	/// zh: '在发送设备上输入 · 轻点复制'
	String get lanPinHelp => '在发送设备上输入 · 轻点复制';

	/// zh: '地址已复制'
	String get lanAddressCopied => '地址已复制';

	/// zh: '内容已是最新，没有变更'
	String get lanUpToDate => '内容已是最新，没有变更';

	/// zh: '日记 {diary} 条 · 分类 {category} 条'
	String lanReceived({required Object diary, required Object category}) => '日记 ${diary} 条 · 分类 ${category} 条';

	/// zh: '{base}（{failed} 条失败）'
	String lanReceivedFailed({required Object base, required Object failed}) => '${base}（${failed} 条失败）';

	/// zh: '等待发送方连接…'
	String get lanWaiting => '等待发送方连接…';

	/// zh: '正在接收'
	String get lanReceiving => '正在接收';

	/// zh: '正在保存…'
	String get lanSaving => '正在保存…';

	/// zh: '接收完成'
	String get lanDone => '接收完成';

	/// zh: '部分内容没有收全，请检查存储空间后重新接收；在确认齐全之前不要删除发送方的数据'
	String get lanDonePartialHint => '部分内容没有收全，请检查存储空间后重新接收；在确认齐全之前不要删除发送方的数据';

	/// zh: '可继续接收，配对码不变'
	String get lanDoneHint => '可继续接收，配对码不变';

	/// zh: '接收失败'
	String get lanFailed => '接收失败';

	/// zh: '配对码不变，对方可直接重试'
	String get lanFailedHint => '配对码不变，对方可直接重试';

	/// zh: '本机地址'
	String get lanLocalAddress => '本机地址';

	/// zh: '未连接 Wi-Fi，无法获取本机地址'
	String get lanNoWifi => '未连接 Wi-Fi，无法获取本机地址';

	/// zh: '云端缺少密钥文件，任何密码都无法解开。'
	String get keyGuardMissing => '云端缺少密钥文件，任何密码都无法解开。';

	/// zh: '云端数据已加密'
	String get keyGuardTitle => '云端数据已加密';

	/// zh: '本机密钥与云端不一致，请输入云端的加密密码。'
	String get keyGuardMessageMismatch => '本机密钥与云端不一致，请输入云端的加密密码。';

	/// zh: '输入加密密码以继续同步。'
	String get keyGuardMessage => '输入加密密码以继续同步。';

	/// zh: '加密密码'
	String get keyGuardHint => '加密密码';

	/// zh: '解锁'
	String get keyGuardConfirm => '解锁';

	/// zh: '请输入密码'
	String get keyNeedPassword => '请输入密码';

	/// zh: '密码不正确'
	String get keyGuardWrong => '密码不正确';

	/// zh: '已解锁'
	String get keyConfigured => '已解锁';

	/// zh: '端到端加密'
	String get e2eTitle => '端到端加密';

	/// zh: '已开启'
	String get e2eOn => '已开启';

	/// zh: '未开启'
	String get e2eOff => '未开启';

	/// zh: '管理加密'
	String get e2eManage => '管理加密';

	/// zh: '两次输入的密码不一致'
	String get keyMismatch => '两次输入的密码不一致';

	/// zh: '新密码'
	String get keyNew => '新密码';

	/// zh: '加密密码'
	String get keyPassword => '加密密码';

	/// zh: '确认密码'
	String get keyConfirm => '确认密码';

	/// zh: '关闭加密'
	String get keyTurnOff => '关闭加密';

	/// zh: '密码已修改'
	String get keyChanged => '密码已修改';

	/// zh: '加密云端数据？'
	String get keyEncryptCloudTitle => '加密云端数据？';

	/// zh: '云端已有的日记、分类与媒体将被加密，密钥由你的密码保护。'
	String get keyEncryptCloudMessage => '云端已有的日记、分类与媒体将被加密，密钥由你的密码保护。';

	/// zh: '继续'
	String get keyContinue => '继续';

	/// zh: '密钥写入云端失败：{error}'
	String keyWriteFailed({required Object error}) => '密钥写入云端失败：${error}';

	/// zh: '云端已加密：{report}'
	String keyCloudEncrypted({required Object report}) => '云端已加密：${report}';

	/// zh: '加密已开启'
	String get keyEncryptionOn => '加密已开启';

	/// zh: '关闭加密？'
	String get keyDecryptTitle => '关闭加密？';

	/// zh: '云端数据将解密为明文，密钥文件随之删除。'
	String get keyDecryptMessage => '云端数据将解密为明文，密钥文件随之删除。';

	/// zh: '{failed} 个文件未能解密，加密保持开启，请稍后重试。'
	String keyDecryptPartial({required Object failed}) => '${failed} 个文件未能解密，加密保持开启，请稍后重试。';

	/// zh: '{failed} 个文件未能加密，仍为明文。关闭后重新开启加密即可补齐。'
	String keyEncryptPartial({required Object failed}) => '${failed} 个文件未能加密，仍为明文。关闭后重新开启加密即可补齐。';

	/// zh: '加密已关闭'
	String get keyEncryptionOff => '加密已关闭';

	/// zh: '重新加密失败：{error}'
	String keyReCipherFailed({required Object error}) => '重新加密失败：${error}';

	/// zh: '云端为空，已保存密钥'
	String get keyRemoteEmpty => '云端为空，已保存密钥';

	/// zh: '正在处理云端数据'
	String get keyProcessing => '正在处理云端数据';

	/// zh: '准备'
	String get keyPreparing => '准备';

	/// zh: '已解锁'
	String get keyUnlocked => '已解锁';

	/// zh: '本机密码已修改，解锁云端后自动同步'
	String get keyChangedLocalOnly => '本机密码已修改，解锁云端后自动同步';

	/// zh: '无法读取云端：{error}'
	String keyRemoteProbeFailed({required Object error}) => '无法读取云端：${error}';

	/// zh: '密码不匹配'
	String get keyRemoteMismatchTitle => '密码不匹配';

	/// zh: '这个密码解不开云端数据。可以返回重试，或重置云端。'
	String get keyRemoteMismatchMessage => '这个密码解不开云端数据。可以返回重试，或重置云端。';

	/// zh: '同步已暂停'
	String get keyConflictTitle => '同步已暂停';

	/// zh: '云端加密与本机不一致，点击处理'
	String get keyConflictSubtitle => '云端加密与本机不一致，点击处理';

	/// zh: '已锁定'
	String get e2eLocked => '已锁定';

	/// zh: '云端数据由其他密码加密，同步已暂停。'
	String get keyLockedNotice => '云端数据由其他密码加密，同步已暂停。';

	/// zh: '输入密码解锁'
	String get keyUnlockAction => '输入密码解锁';

	/// zh: '忘记密码，重置云端'
	String get keyForgotReset => '忘记密码，重置云端';

	/// zh: '忘记密码？'
	String get keyForgot => '忘记密码？';

	/// zh: '修改密码'
	String get keyChangeAction => '修改密码';

	/// zh: '开启加密'
	String get keyEnableAction => '开启加密';

	/// zh: '暂不加密'
	String get keySkipEncryption => '暂不加密';

	/// zh: '无法解密云端'
	String get keyMissingTitle => '无法解密云端';

	/// zh: '重置云端'
	String get keyResetAction => '重置云端';

	/// zh: '重置云端？'
	String get keyResetTitle => '重置云端？';

	/// zh: '云端文件将被清空，本机数据不受影响。'
	String get keyResetMessage => '云端文件将被清空，本机数据不受影响。';

	/// zh: '清空并重置'
	String get keyResetConfirm => '清空并重置';

	/// zh: '正在清空云端'
	String get keyWiping => '正在清空云端';

	/// zh: '已清空 {count} 个文件'
	String keyWiped({required Object count}) => '已清空 ${count} 个文件';

	/// zh: '{failed} 个文件未能删除，可稍后再次重置'
	String keyWipePartial({required Object failed}) => '${failed} 个文件未能删除，可稍后再次重置';

	/// zh: '清空失败：{error}'
	String keyWipeFailed({required Object error}) => '清空失败：${error}';

	/// zh: '云端未加密'
	String get keyRemoteDecryptedTitle => '云端未加密';

	/// zh: '本机开着端到端加密，云端却是明文，可能是其他设备关闭了加密或重置了云端。'
	String get keyRemoteDecryptedMessage => '本机开着端到端加密，云端却是明文，可能是其他设备关闭了加密或重置了云端。';

	/// zh: '用本机密码加密云端'
	String get keyRemoteDecryptedEncrypt => '用本机密码加密云端';

	/// zh: '本机也关闭加密'
	String get keyRemoteDecryptedTurnOff => '本机也关闭加密';

	/// zh: '暂不同步'
	String get keyNotNow => '暂不同步';

	/// zh: '云端已是明文而本机开着加密，同步已暂停，请到同步设置中处理'
	String get errRemoteDecrypted => '云端已是明文而本机开着加密，同步已暂停，请到同步设置中处理';

	/// zh: '云端由另一把密钥加密，本机密钥解不开，已中止同步以免覆盖云端密钥文件'
	String get errKeyConflict => '云端由另一把密钥加密，本机密钥解不开，已中止同步以免覆盖云端密钥文件';

	/// zh: '发送方通常会自动发现本机，也可手动输入上方地址。接收期间请保持本页打开。'
	String get lanReceiveHint => '发送方通常会自动发现本机，也可手动输入上方地址。接收期间请保持本页打开。';

	/// zh: '远端密钥文件已损坏（非 JSON 对象）'
	String get errKeyfileCorrupt => '远端密钥文件已损坏（非 JSON 对象）';

	/// zh: '远端密钥文件已损坏（KDF 参数缺失）'
	String get errKeyfileKdfMissing => '远端密钥文件已损坏（KDF 参数缺失）';

	/// zh: '远端密钥文件的 KDF 参数超出允许范围'
	String get errKeyfileKdfRange => '远端密钥文件的 KDF 参数超出允许范围';

	/// zh: '远端密钥文件解析失败：{error}'
	String errKeyfileParse({required Object error}) => '远端密钥文件解析失败：${error}';

	/// zh: '远端密钥文件已损坏（字段缺失）'
	String get errKeyfileFields => '远端密钥文件已损坏（字段缺失）';

	/// zh: '远端密钥文件版本不兼容（v{version}，本机支持 ≤ v{supported}），请升级客户端'
	String errKeyfileVersion({required Object version, required Object supported}) => '远端密钥文件版本不兼容（v${version}，本机支持 ≤ v${supported}），请升级客户端';

	/// zh: '备份格式版本不兼容：数据是 v{remote}，本机支持 v{local}。请用对应版本的客户端处理，不要用当前版本覆盖它'
	String errManifestVersion({required Object remote, required Object local}) => '备份格式版本不兼容：数据是 v${remote}，本机支持 v${local}。请用对应版本的客户端处理，不要用当前版本覆盖它';

	/// zh: '备份清单的 entries 字段已损坏（非对象），已中止以防丢失条目'
	String get errManifestEntriesCorrupt => '备份清单的 entries 字段已损坏（非对象），已中止以防丢失条目';

	/// zh: '文件解密失败：密钥可能不匹配'
	String get errDecryptFailed => '文件解密失败：密钥可能不匹配';

	/// zh: '远端 manifest 已损坏（非 JSON 对象），已中止同步以防丢失远端条目'
	String get errManifestCorrupt => '远端 manifest 已损坏（非 JSON 对象），已中止同步以防丢失远端条目';

	/// zh: '远端 manifest 格式异常，无法重新加密'
	String get errManifestReCipher => '远端 manifest 格式异常，无法重新加密';

	/// zh: 'manifest 写入被其它设备并发覆盖，已中止重新加密'
	String get errManifestRace => 'manifest 写入被其它设备并发覆盖，已中止重新加密';

	/// zh: 'manifest 写入被其它设备并发覆盖，已中止本次推送（本地与远端数据均未被破坏，请重试）'
	String get errManifestRacePush => 'manifest 写入被其它设备并发覆盖，已中止本次推送（本地与远端数据均未被破坏，请重试）';

	/// zh: '无法确认云端密钥文件的归属（清单读不到或已损坏），已中止本次同步以免覆盖它'
	String get errKeyfileOwnerUnknown => '无法确认云端密钥文件的归属（清单读不到或已损坏），已中止本次同步以免覆盖它';

	/// zh: '本机没有密钥文件（keys.json）缓存，无法初始化加密远端。请在密钥管理里重设密码后重试。'
	String get errKeyfileNoLocalCache => '本机没有密钥文件（keys.json）缓存，无法初始化加密远端。请在密钥管理里重设密码后重试。';

	/// zh: '媒体名不合法，已跳过该条目：{name}'
	String errMediaNameInvalid({required Object name}) => '媒体名不合法，已跳过该条目：${name}';

	/// zh: '不是有效的 Moodiary 备份文件'
	String get errNotBackup => '不是有效的 Moodiary 备份文件';

	/// zh: '这是 2.8.0 之前版本的备份，新版不支持导入；请先在旧版本中恢复，再升级到新版'
	String get errLegacyBackup => '这是 2.8.0 之前版本的备份，新版不支持导入；请先在旧版本中恢复，再升级到新版';

	/// zh: '备份文件解析失败：{error}'
	String errBackupParse({required Object error}) => '备份文件解析失败：${error}';

	/// zh: '对方不是 Moodiary 局域网接收端'
	String get errNotReceiver => '对方不是 Moodiary 局域网接收端';

	/// zh: '版本不兼容：发送方 {sender}，接收方 {receiver}。请将两台设备的 Moodiary 升级到同一版本'
	String errVersionMismatchDetail({required Object sender, required Object receiver}) => '版本不兼容：发送方 ${sender}，接收方 ${receiver}。请将两台设备的 Moodiary 升级到同一版本';

	/// zh: '对方设备未在接收，请确认已打开「局域网接收」'
	String get errReceiverOffline => '对方设备未在接收，请确认已打开「局域网接收」';

	/// zh: '请先完成 S3 配置'
	String get errS3Config => '请先完成 S3 配置';

	/// zh: '请先完成 WebDAV 配置'
	String get errWebdavConfig => '请先完成 WebDAV 配置';

	/// zh: '密码不正确，无法解开密钥文件'
	String get errWrongKeyPassword => '密码不正确，无法解开密钥文件';

	/// zh: '密钥派生失败：{error}'
	String errKdf({required Object error}) => '密钥派生失败：${error}';

	/// zh: '另一台设备正在同步，请稍后再试'
	String get errLocked => '另一台设备正在同步，请稍后再试';

	/// zh: '部分媒体文件上传失败，已跳过此日记'
	String get errMediaUpload => '部分媒体文件上传失败，已跳过此日记';

	/// zh: '远端文件已加密，但当前未配置用户密钥'
	String get errNoUserKey => '远端文件已加密，但当前未配置用户密钥';

	/// zh: '读取远端对象失败（{key}）：{error}'
	String errReadRemote({required Object key, required Object error}) => '读取远端对象失败（${key}）：${error}';

	/// zh: '条件创建远端对象失败（{key}）：{error}'
	String errCreateRemote({required Object key, required Object error}) => '条件创建远端对象失败（${key}）：${error}';

	/// zh: '尚未配置同步后端'
	String get errNoBackend => '尚未配置同步后端';

	/// zh: '远端 manifest 格式异常'
	String get errManifestBroken => '远端 manifest 格式异常';

	/// zh: '上传 / 导出中：{backend}'
	String uploading({required Object backend}) => '上传 / 导出中：${backend}';

	/// zh: '下载 / 导入中：{backend}'
	String downloading({required Object backend}) => '下载 / 导入中：${backend}';

	/// zh: '同步中：{backend}'
	String syncing({required Object backend}) => '同步中：${backend}';

	/// zh: '云端同步中：{parts}'
	String pendingSummary({required Object parts}) => '云端同步中：${parts}';

	/// zh: '{count} 篇待下载'
	String pendingNew({required Object count}) => '${count} 篇待下载';

	/// zh: '{count} 篇待更新'
	String pendingUpdate({required Object count}) => '${count} 篇待更新';

	/// zh: '远端为空（尚未上传任何备份）'
	String get warnRemoteEmpty => '远端为空（尚未上传任何备份）';

	/// zh: '{count} 个条目同步失败已跳过'
	String warnFailedSkipped({required Object count}) => '${count} 个条目同步失败已跳过';

	/// zh: '有 {count} 个媒体文件没有下载成功，相关日记的图片/录音可能缺失'
	String warnMediaFailed({required Object count}) => '有 ${count} 个媒体文件没有下载成功，相关日记的图片/录音可能缺失';

	/// zh: '已手动停止，剩余条目将在下次同步继续'
	String get warnStopped => '已手动停止，剩余条目将在下次同步继续';

	/// zh: '{count} 条失败'
	String warnFailedCount({required Object count}) => '${count} 条失败';

	/// zh: '日记 {diary} + 分类 {category} + 媒体 {media}（耗时 {ms}ms）'
	String reCipherSummary({required Object diary, required Object category, required Object media, required Object ms}) => '日记 ${diary} + 分类 ${category} + 媒体 ${media}（耗时 ${ms}ms）';

	/// zh: '{base} {failed} 个对象失败已跳过'
	String reCipherFailedSuffix({required Object base, required Object failed}) => '${base}\n${failed} 个对象失败已跳过';

	/// zh: '准备'
	String get stepPrepare => '准备';

	/// zh: '日记 {id}'
	String stepDiary({required Object id}) => '日记 ${id}';

	/// zh: '分类 {id}'
	String stepCategory({required Object id}) => '分类 ${id}';

	/// zh: '地点 {id}'
	String stepPlace({required Object id}) => '地点 ${id}';

	/// zh: '媒体信息 {id}'
	String stepMediaInfo({required Object id}) => '媒体信息 ${id}';

	/// zh: '媒体 {ref}'
	String stepMedia({required Object ref}) => '媒体 ${ref}';

	/// zh: '写回 manifest'
	String get stepManifest => '写回 manifest';

	/// zh: '同步未完成'
	String get statusPartial => '同步未完成';

	/// zh: '没有需要同步的内容'
	String get summaryUpToDate => '没有需要同步的内容';

	/// zh: '上传 {count} 篇日记'
	String summaryUploadedDiaries({required Object count}) => '上传 ${count} 篇日记';

	/// zh: '上传 {count} 个分类'
	String summaryUploadedCategories({required Object count}) => '上传 ${count} 个分类';

	/// zh: '下载 {count} 篇日记'
	String summaryDownloadedDiaries({required Object count}) => '下载 ${count} 篇日记';

	/// zh: '下载 {count} 个分类'
	String summaryDownloadedCategories({required Object count}) => '下载 ${count} 个分类';

	/// zh: '媒体 {count} 个'
	String summaryMedia({required Object count}) => '媒体 ${count} 个';

	/// zh: '配对码错误次数过多，本次接收已锁定，请重新开始接收以更换配对码'
	String get lanAuthLocked => '配对码错误次数过多，本次接收已锁定，请重新开始接收以更换配对码';

	/// zh: '写入远端对象失败（{key}）：{error}'
	String errWriteRemote({required Object key, required Object error}) => '写入远端对象失败（${key}）：${error}';

	/// zh: '删除远端对象失败（{key}）：{error}'
	String errDeleteRemote({required Object key, required Object error}) => '删除远端对象失败（${key}）：${error}';

	/// zh: '列出远端对象失败：{error}'
	String errListRemote({required Object error}) => '列出远端对象失败：${error}';

	/// zh: '查询远端对象失败（{key}）：{error}'
	String errStatRemote({required Object key, required Object error}) => '查询远端对象失败（${key}）：${error}';

	/// zh: 'Bucket「{bucket}」不存在'
	String errBucketMissing({required Object bucket}) => 'Bucket「${bucket}」不存在';

	/// zh: '自动同步中：{backend}'
	String syncingAuto({required Object backend}) => '自动同步中：${backend}';

	/// zh: '手动'
	String get triggerManual => '手动';

	/// zh: '变更'
	String get triggerChange => '变更';

	/// zh: '关闭日记'
	String get triggerClose => '关闭日记';

	/// zh: '轮询'
	String get triggerPoll => '轮询';

	/// zh: '回到前台'
	String get triggerResume => '回到前台';

	/// zh: '网络恢复'
	String get triggerNetwork => '网络恢复';

	/// zh: '{seconds} 秒'
	String elapsedSeconds({required Object seconds}) => '${seconds} 秒';

	/// zh: '本地 {count} 篇待上传'
	String pendingLocal({required Object count}) => '本地 ${count} 篇待上传';

	/// zh: '已连接'
	String get healthConnected => '已连接';

	/// zh: '无法连接到 {backend}'
	String healthUnreachable({required Object backend}) => '无法连接到 ${backend}';

	/// zh: '用户名或密码已失效'
	String get healthAuthFailed => '用户名或密码已失效';

	/// zh: '云端密钥与本机不一致'
	String get healthKeyConflict => '云端密钥与本机不一致';

	/// zh: '无法连接'
	String get healthUnreachableShort => '无法连接';

	/// zh: '凭据失效'
	String get healthAuthFailedShort => '凭据失效';

	/// zh: '密钥冲突'
	String get healthKeyConflictShort => '密钥冲突';

	/// zh: '自 {time} 起'
	String healthSince({required Object time}) => '自 ${time} 起';

	/// zh: '关闭日记后几秒内推送；每 {interval} 检查其它设备的变更'
	String autoSyncSubtitleDetail({required Object interval}) => '关闭日记后几秒内推送；每 ${interval} 检查其它设备的变更';

	/// zh: '远端恢复可达'
	String get reasonRecovered => '远端恢复可达';

	/// zh: '仅问题'
	String get logFilterProblems => '仅问题';

	/// zh: '已停止'
	String get logRunStopped => '已停止';

	/// zh: '失败'
	String get logRunFailed => '失败';

	/// zh: '未完成'
	String get logRunPartial => '未完成';

	/// zh: '部分完成'
	String get logBatchPartial => '部分完成';

	/// zh: '结果待确认'
	String get logBatchUnknown => '结果待确认';

	/// zh: '已确认变更 {items} 项，媒体传输 {media} 个'
	String logBatchChanged({required Object items, required Object media}) => '已确认变更 ${items} 项，媒体传输 ${media} 个';

	/// zh: '记录失败 {items} 项，媒体失败 {media} 个'
	String logBatchFailed({required Object items, required Object media}) => '记录失败 ${items} 项，媒体失败 ${media} 个';

	/// zh: '{direction} · 日记 {diaries}，分类 {categories}，地点 {places}，媒体 {media}'
	String logBatchDirection({required Object direction, required Object diaries, required Object categories, required Object places, required Object media}) => '${direction} · 日记 ${diaries}，分类 ${categories}，地点 ${places}，媒体 ${media}';

	/// zh: '推送时跳过了 {count} 篇打开中的日记'
	String logBatchSkipped({required Object count}) => '推送时跳过了 ${count} 篇打开中的日记';

	/// zh: '日志未记录完整任务清单，未处理总数未知。'
	String get logBatchPending => '日志未记录完整任务清单，未处理总数未知。';

	/// zh: '查看失败事件'
	String get logBatchIssues => '查看失败事件';

	/// zh: '本机日志未收录全部失败明细。'
	String get logBatchNoIssues => '本机日志未收录全部失败明细。';

	/// zh: '查看冲突事件'
	String get logBatchConflicts => '查看冲突事件';

	/// zh: '查看本次完成明细'
	String get logReceipt => '查看本次完成明细';

	/// zh: '手动 WebDAV · 本机历史记录。仅显示有完整结果的阶段，不代表当前连接状态或全部数据已同步。'
	String get logReceiptScope => '手动 WebDAV · 本机历史记录。仅显示有完整结果的阶段，不代表当前连接状态或全部数据已同步。';

	/// zh: '阶段内日志 · 事件数不等于变更数'
	String get logPhaseEvents => '阶段内日志 · 事件数不等于变更数';

	/// zh: '全部日志事件'
	String get logBatchEvents => '全部日志事件';

	/// zh: '已是最新'
	String get logRunUpToDate => '已是最新';

	/// zh: '同步'
	String get directionSync => '同步';

	/// zh: '{ms} 毫秒'
	String elapsedMillis({required Object ms}) => '${ms} 毫秒';

	/// zh: '同步'
	String get consoleTitle => '同步';

	/// zh: '自动同步 · 每 {interval}'
	String autoSyncEvery({required Object interval}) => '自动同步 · 每 ${interval}';

	/// zh: '自动同步已关闭'
	String get autoSyncOff => '自动同步已关闭';

	/// zh: '{minutes} 分 {seconds} 秒后'
	String nextPollIn({required Object minutes, required Object seconds}) => '${minutes} 分 ${seconds} 秒后';

	/// zh: '{seconds} 秒后'
	String nextPollInSeconds({required Object seconds}) => '${seconds} 秒后';

	/// zh: '远端 {count}'
	String remoteCount({required Object count}) => '远端 ${count}';

	/// zh: '连接'
	String get logHealth => '连接';

	/// zh: '上次成功 {time}'
	String lastSuccess({required Object time}) => '上次成功 ${time}';

	/// zh: 'WebDAV 仅在手动操作时同步。'
	String get manualOnlyNotice => 'WebDAV 仅在手动操作时同步。';
}

// Path: ui
class Translations$ui$zh {
	Translations$ui$zh.internal(this._root);

	final Translations _root; // ignore: unused_field

	// Translations

	/// zh: '保存到相册'
	String get imageBrowserSave => '保存到相册';

	/// zh: '已保存到相册'
	String get imageBrowserSaved => '已保存到相册';

	/// zh: '保存失败'
	String get imageBrowserSaveFailed => '保存失败';

	/// zh: '图片信息'
	String get imageBrowserInfo => '图片信息';

	/// zh: '链接'
	String get imageBrowserInfoUrl => '链接';

	/// zh: '分辨率'
	String get imageBrowserInfoResolution => '分辨率';

	/// zh: '大小'
	String get imageBrowserInfoSize => '大小';

	/// zh: '格式'
	String get imageBrowserInfoFormat => '格式';

	/// zh: '解码'
	String get imageBrowserInfoDecode => '解码';

	/// zh: '分块（按需解可见区域）'
	String get imageBrowserDecodeTiled => '分块（按需解可见区域）';

	/// zh: '分块（经 baseline 副本）'
	String get imageBrowserDecodeTiledBaseline => '分块（经 baseline 副本）';

	/// zh: '整图（最长边 4096 封顶）'
	String get imageBrowserDecodeWhole => '整图（最长边 4096 封顶）';

	/// zh: '整图（progressive JPEG，未超过 4096 不需要分块）'
	String get imageBrowserDecodeWholeProgressive => '整图（progressive JPEG，未超过 4096 不需要分块）';

	/// zh: '修改时间'
	String get imageBrowserInfoModified => '修改时间';

	/// zh: '视频加载失败'
	String get videoPlayerLoadFailed => '视频加载失败';

	/// zh: '播放'
	String get play => '播放';

	/// zh: '暂停'
	String get pause => '暂停';

	/// zh: '播放进度'
	String get playbackProgress => '播放进度';

	/// zh: '重播'
	String get videoPlayerReplay => '重播';

	/// zh: '亮度'
	String get videoPlayerBrightness => '亮度';

	/// zh: '音量'
	String get videoPlayerVolume => '音量';

	/// zh: '{speed: String}× 倍速播放中'
	String videoPlayerSpeedBoost({required String speed}) => '${speed}× 倍速播放中';
}

// Path: editor.toolbar
class Translations$editor$toolbar$zh {
	Translations$editor$toolbar$zh.internal(this._root);

	final Translations _root; // ignore: unused_field

	// Translations

	/// zh: '插入'
	String get insert => '插入';

	/// zh: '格式'
	String get format => '格式';

	/// zh: '待办'
	String get task => '待办';

	/// zh: '图片'
	String get image => '图片';

	/// zh: '链接'
	String get link => '链接';

	/// zh: '双链'
	String get diaryLink => '双链';

	/// zh: '切回键盘'
	String get showKeyboard => '切回键盘';

	/// zh: '收起键盘'
	String get hideKeyboard => '收起键盘';

	/// zh: '粗体'
	String get bold => '粗体';

	/// zh: '斜体'
	String get italic => '斜体';

	/// zh: '下划线'
	String get underline => '下划线';

	/// zh: '删除线'
	String get strike => '删除线';

	/// zh: '高亮'
	String get highlight => '高亮';

	/// zh: '行内代码'
	String get inlineCode => '行内代码';

	/// zh: '正文'
	String get paragraph => '正文';

	/// zh: '无序'
	String get bulletList => '无序';

	/// zh: '有序'
	String get orderedList => '有序';

	/// zh: '待办'
	String get taskList => '待办';

	/// zh: '取消缩进'
	String get outdent => '取消缩进';

	/// zh: '缩进'
	String get indent => '缩进';

	/// zh: '引用'
	String get quote => '引用';

	/// zh: '代码块'
	String get codeBlock => '代码块';

	/// zh: '清除格式'
	String get clearFormat => '清除格式';

	/// zh: '媒体与文件'
	String get mediaAndFiles => '媒体与文件';

	/// zh: '内容块'
	String get blocks => '内容块';

	/// zh: '相册'
	String get gallery => '相册';

	/// zh: '拍照'
	String get camera => '拍照';

	/// zh: '视频'
	String get video => '视频';

	/// zh: '录音'
	String get record => '录音';

	/// zh: '音频'
	String get audio => '音频';

	/// zh: '附件'
	String get attachment => '附件';

	/// zh: '表格'
	String get table => '表格';

	/// zh: '分割线'
	String get divider => '分割线';

	/// zh: '查看'
	String get view => '查看';

	/// zh: '宽度'
	String get width => '宽度';

	/// zh: '原始大小'
	String get originalSize => '原始大小';

	/// zh: '原始'
	String get original => '原始';

	/// zh: '上移'
	String get moveUp => '上移';

	/// zh: '下移'
	String get moveDown => '下移';

	/// zh: '删除'
	String get delete => '删除';

	/// zh: '打开'
	String get open => '打开';

	/// zh: '重命名'
	String get rename => '重命名';

	/// zh: '样式'
	String get style => '样式';

	/// zh: '实线'
	String get dividerSolid => '实线';

	/// zh: '虚线'
	String get dividerDashed => '虚线';

	/// zh: '点线'
	String get dividerDotted => '点线';

	/// zh: '双线'
	String get dividerDouble => '双线';

	/// zh: '波浪线'
	String get dividerWavy => '波浪线';

	/// zh: '文字分隔'
	String get dividerText => '文字分隔';

	/// zh: '分隔文字'
	String get dividerLabel => '分隔文字';

	/// zh: '加行'
	String get tableAddRow => '加行';

	/// zh: '删行'
	String get tableDeleteRow => '删行';

	/// zh: '加列'
	String get tableAddColumn => '加列';

	/// zh: '删列'
	String get tableDeleteColumn => '删列';

	/// zh: '表格'
	String get tableMenu => '表格';

	/// zh: '表头'
	String get tableHeaderRow => '表头';

	/// zh: '删除表格'
	String get tableDelete => '删除表格';

	/// zh: '复制代码'
	String get copyCode => '复制代码';

	/// zh: '跳出代码块'
	String get exitCode => '跳出代码块';

	/// zh: '打开链接'
	String get openLink => '打开链接';

	/// zh: '复制链接'
	String get copyLink => '复制链接';

	/// zh: '编辑链接'
	String get editLink => '编辑链接';

	/// zh: '移除链接'
	String get removeLink => '移除链接';

	/// zh: '添加链接'
	String get addLinkTitle => '添加链接';

	/// zh: '编辑链接'
	String get editLinkTitle => '编辑链接';

	/// zh: '显示文字'
	String get linkText => '显示文字';

	/// zh: '链接地址'
	String get linkUrl => '链接地址';

	/// zh: '撤销'
	String get undo => '撤销';

	/// zh: '重做'
	String get redo => '重做';

	/// zh: '查找'
	String get find => '查找';

	/// zh: '查找'
	String get findHint => '查找';

	/// zh: '替换为'
	String get replaceHint => '替换为';

	/// zh: '替换'
	String get replace => '替换';

	/// zh: '全部替换'
	String get replaceAll => '全部替换';

	/// zh: '替换'
	String get toggleReplace => '替换';

	/// zh: '上一个'
	String get previousMatch => '上一个';

	/// zh: '下一个'
	String get nextMatch => '下一个';

	/// zh: '关闭查找'
	String get closeFind => '关闭查找';

	/// zh: '{current}/{total}'
	String matchCount({required Object current, required Object total}) => '${current}/${total}';

	/// zh: '编辑器工具栏'
	String get settingsTitle => '编辑器工具栏';

	/// zh: '恢复默认'
	String get resetDefault => '恢复默认';

	/// zh: '预览'
	String get preview => '预览';

	/// zh: '工具栏'
	String get shownSection => '工具栏';

	/// zh: '可添加'
	String get availableSection => '可添加';

	/// zh: '移除工具'
	String get removeTools => '移除工具';

	/// zh: '已选 {count} 项'
	String selectedCount({required Object count}) => '已选 ${count} 项';

	/// zh: '移除'
	String get remove => '移除';

	/// zh: '加到工具栏'
	String get addToToolbar => '加到工具栏';

	/// zh: '附件保存失败'
	String get attachmentFailed => '附件保存失败';

	/// zh: '没有可以打开它的应用'
	String get openFailed => '没有可以打开它的应用';

	/// zh: '插入失败'
	String get insertFailed => '插入失败';
}
