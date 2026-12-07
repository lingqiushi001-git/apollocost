import AppKit
// Reads only shipped application resources; never opens a ledger or preferences.
let bundle = Bundle(path: "/Applications/iCost.app")!
let names = Array(Set((0...161).map { "icon_\($0)" } + ["Currency_CNY", "Currency_USD", "Currency_HKD", "Currency_GBP", "currency_checkmark", "record_currency_refresh", "main_claim", "main_add", "main_arrow_down", "book_widget_icon", "record_claim", "reocrd_discount", "reocrd_fee", "record_back_icon", "record_remark_info_icon", "account_储蓄卡", "account_现金钱包", "main_record_switch_2", "add_record_setup", "beauty_34", "chart_arrow_left", "chart_arrow_right", "chart_classfication", "chart_transfer", "chart_trend", "chart_types", "daily_5", "digital_1", "digital_12", "digital_6", "filter_record_close", "finance_3", "food_14", "food_17", "food_7", "health_12", "health_3", "health_7", "health_9", "icon_112", "icon_113", "icon_115", "icon_12", "icon_124", "icon_127", "icon_144", "icon_146", "icon_151", "icon_2", "icon_26", "icon_35", "icon_45", "icon_46", "icon_71", "icon_76", "icon_80", "icon_83", "icon_84", "icon_86", "icon_96", "icon_98", "keyboard_calendar", "main_budget", "main_money", "money_eye_close", "money_eye_open", "recordType_arrow_more", "recordType_arrow_right", "recordType_more", "record_close", "record_delete", "record_edit", "record_refund", "record_remark_expand", "record_remark_expand_reversed", "record_tag", "record_templete", "school_8", "shop_3", "tabbar_asset_management", "tabbar_chart", "tabbar_record", "tabbar_setup_enter", "transfer_switch", "transfer_switch_v2", "转账", "travel_4", "work_12", "书籍", "住房", "兼职", "奖金", "家人", "工资", "度假", "彩票", "投资", "护肤", "捐赠", "教育", "礼物", "礼金", "社交", "福利", "红包", "维修", "退款", "通讯", "餐饮"])).sorted()
let destination = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
var exported: [String] = []
let requested = CommandLine.arguments.count > 2 ? Array(CommandLine.arguments.dropFirst(2)) : names
for name in requested {
    guard let image = bundle.image(forResource: NSImage.Name(name)), let tiff = image.tiffRepresentation,
          let bitmap = NSBitmapImageRep(data: tiff), let png = bitmap.representation(using: .png, properties: [:]) else {
        fputs("Missing resource: \(name)\n", stderr); continue
    }
    try png.write(to: destination.appendingPathComponent(name + ".png"))
    exported.append(name)
}
print("Exported \(exported.count) shipped icons")
