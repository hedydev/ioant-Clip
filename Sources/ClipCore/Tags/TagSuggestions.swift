import Foundation

/// Bounded local classification. No network, automatic tagging or pre-created tags.
public enum TagSuggestions {
    private struct Rule: Sendable {
        let name: String
        let hex: String
        let domains: [String]
        let terms: [String]
    }
    private static let rules: [Rule] = [
        Rule(name: "Music", hex: "#C155A1", domains: ["spotify.com","music.apple.com","soundcloud.com","bandcamp.com","music.youtube.com"], terms: ["monthly listeners","popular releases","playlist","music album","音乐","歌曲","播放列表","月听众","音楽","음악"]),
        Rule(name: "AI Chat", hex: "#8270D4", domains: ["chatgpt.com","chat.openai.com","claude.ai","gemini.google.com","perplexity.ai","chat.deepseek.com","copilot.microsoft.com"], terms: ["large language model","llm","chatgpt","prompt engineering","人工智能","大模型","生成ai","인공지능"]),
        Rule(name: "Development", hex: "#347BCC", domains: ["github.com","gitlab.com","stackoverflow.com","developer.apple.com","developer.mozilla.org","npmjs.com","pypi.org","dev.to","vercel.com"], terms: ["pull request","unit test","xcode","swiftui","build succeeded","build distribution","api documentation","开发进度","开发计划","项目概览","单元测试","代码审查","プログラミング","프로그래밍"]),
        Rule(name: "Video", hex: "#D85A4B", domains: ["youtube.com","bilibili.com","tiktok.com","douyin.com","vimeo.com","netflix.com","twitch.tv"], terms: ["video tutorial","video player","watch video","视频教程","视频播放","動画","동영상"]),
        Rule(name: "Reference", hex: "#66798E", domains: ["wikipedia.org","britannica.com","archive.org","baike.baidu.com"], terms: ["encyclopedia","reference manual","百科","参考手册","百科事典","백과사전"]),
        Rule(name: "Design", hex: "#DC8246", domains: ["figma.com","behance.net","dribbble.com","pinterest.com","canva.com","unsplash.com"], terms: ["design system","typography","user interface","ui design","设计系统","界面设计","配色方案","デザイン","디자인"]),
        Rule(name: "News", hex: "#567D97", domains: ["reuters.com","apnews.com","bbc.com","bbc.co.uk","nytimes.com","theguardian.com","news.google.com"], terms: ["breaking news","press release","news report","新闻报道","突发新闻","ニュース","뉴스"]),
        Rule(name: "Finance", hex: "#29966A", domains: ["finance.yahoo.com","bloomberg.com","tradingview.com","investing.com","morningstar.com"], terms: ["stock market","interest rate","financial statement","股票市场","财报","投资组合","金融市場","금융"]),
        Rule(name: "Crypto", hex: "#D5A22B", domains: ["coinmarketcap.com","coingecko.com","etherscan.io","binance.com","coinbase.com","defillama.com"], terms: ["blockchain","bitcoin","ethereum","cryptocurrency","区块链","比特币","加密货币","暗号資産","암호화폐"]),
        Rule(name: "Study", hex: "#5A9DB9", domains: ["coursera.org","edx.org","khanacademy.org","udemy.com","quizlet.com","duolingo.com"], terms: ["study notes","practice questions","online course","错题","练习题","知识点","学习笔记","学習","학습"]),
        Rule(name: "Research", hex: "#5472B5", domains: ["arxiv.org","pubmed.ncbi.nlm.nih.gov","scholar.google.com","nature.com","science.org","doi.org"], terms: ["research paper","peer reviewed","abstract and methods","学术论文","研究论文","査読","연구 논문"]),
        Rule(name: "Shopping", hex: "#D86587", domains: ["amazon.com","amazon.sg","amazon.co.jp","taobao.com","tmall.com","jd.com","ebay.com","etsy.com","shopee.sg"], terms: ["add to cart","product review","checkout","购物车","商品详情","商品レビュー","장바구니"]),
        Rule(name: "Travel", hex: "#2498AA", domains: ["booking.com","airbnb.com","tripadvisor.com","trip.com","expedia.com"], terms: ["travel itinerary","hotel reservation","flight booking","旅游攻略","航班预订","酒店预订","旅行","여행"]),
        Rule(name: "Food", hex: "#C4893B", domains: ["allrecipes.com","seriouseats.com","foodnetwork.com","xiachufang.com","yelp.com"], terms: ["recipe ingredients","cooking instructions","餐厅菜单","菜谱","食材","レシピ","레시피"]),
        Rule(name: "Health", hex: "#49A89B", domains: ["mayoclinic.org","medlineplus.gov","who.int","nhs.uk","healthline.com"], terms: ["clinical guideline","medical symptoms","workout plan","医疗健康","健身计划","健康管理","健康","건강"]),
        Rule(name: "Social", hex: "#AD74B8", domains: ["reddit.com","x.com","twitter.com","facebook.com","instagram.com","threads.net","weibo.com","xiaohongshu.com"], terms: ["social media","community discussion","社交媒体","社区讨论","ソーシャル","소셜"]),
        Rule(name: "Gaming", hex: "#795AC5", domains: ["steampowered.com","steamcommunity.com","ign.com","gamespot.com","minecraft.net","epicgames.com"], terms: ["game guide","patch notes","gameplay","游戏攻略","游戏更新","ゲーム","게임"]),
        Rule(name: "Work", hex: "#657B72", domains: ["linkedin.com","notion.so","slack.com","trello.com","asana.com","atlassian.com"], terms: ["project management","job posting","work plan","工作计划","项目管理","招聘信息","仕事","업무"]),
        Rule(name: "Meeting", hex: "#92705B", domains: ["meet.google.com","zoom.us","teams.microsoft.com"], terms: ["meeting minutes","meeting agenda","会议纪要","会议议程","会議","회의"]),
        Rule(name: "Documents", hex: "#8697AD", domains: ["docs.google.com","drive.google.com","dropbox.com","office.com","onedrive.live.com"], terms: ["invoice","receipt no.","发票","订单编号","請求書","영수증"]),
        Rule(name: "Government", hex: "#9C7950", domains: ["gov.sg","gov.cn","usa.gov","gov.uk","europa.eu"], terms: ["public notice","government policy","政府公告","政策文件","行政","정부"]),
        Rule(name: "Science", hex: "#468F79", domains: ["nasa.gov","esa.int","scientificamerican.com","space.com"], terms: ["astronomy","scientific discovery","天文学","科学发现","科学","과학"]),
        Rule(name: "Sports", hex: "#A2A846", domains: ["espn.com","fifa.com","nba.com","olympics.com"], terms: ["match result","league standings","比赛结果","体育赛事","スポーツ","스포츠"]),
        Rule(name: "Technology", hex: "#397E88", domains: ["techcrunch.com","theverge.com","arstechnica.com","wired.com"], terms: ["product launch","technology review","科技新闻","科技产品","技術ニュース","기술"]),
        Rule(name: "Search", hex: "#3B91C1", domains: ["bing.com","duckduckgo.com","search.yahoo.com","baidu.com","sogou.com","search.naver.com","search.brave.com"], terms: []),
        Rule(name: "Support", hex: "#628C63", domains: ["support.apple.com","support.google.com","support.microsoft.com","help.openai.com","support.mozilla.org"], terms: ["troubleshooting guide","technical support","故障排除","技术支持","サポート情報","문제 해결"]),
        Rule(name: "Law", hex: "#866A9B", domains: ["law.justia.com","nysenate.gov","law.cornell.edu","nypublic.law","newyork.public.law","legislation.gov.uk","sso.agc.gov.sg"], terms: ["vehicle and traffic law","legal statute","court judgment","法律条文","司法判决","法令","법률"]),
        Rule(name: "Web", hex: "#7893A5", domains: [], terms: []),
        Rule(name: "Image", hex: "#B980A2", domains: [], terms: []),
        Rule(name: "Local Project", hex: "#8A909B", domains: [], terms: [])
    ]
    public static var categoryNames: [String] { rules.map(\.name) }
    public static func color(for name: String) -> TagColor {
        rules.first { TagColor.key($0.name) == TagColor.key(name) }
            .flatMap { TagColor(rawValue:$0.hex) } ?? .gray
    }
    private static func matches(_ host: String, _ domain: String) -> Bool {
        host == domain || host.hasSuffix("." + domain)
    }
    private static func containsTerm(_ text: String, _ term: String) -> Bool {
        guard term.unicodeScalars.allSatisfy({ $0.isASCII }) else { return text.contains(term) }
        let escaped = NSRegularExpression.escapedPattern(for:term)
        return text.range(of:"(?<![a-z0-9])" + escaped + "(?![a-z0-9])",options:.regularExpression) != nil
    }
    public static func forNote(_ note: Note, existingTags: [String] = [], dismissed: Set<String> = []) -> [String] {
        var scores: [String:Int] = [:]
        let assigned = Set(note.tags.map(TagColor.key))
        let excluded = assigned.union(dismissed.map(TagColor.key))
        let parts = Array(note.parts.prefix(12))
        let title = String(note.title.prefix(512)).lowercased()
        let body = parts.map { String($0.text.prefix(2500)) }.joined(separator:"\n").lowercased()
        let hosts = parts.compactMap { $0.sourceURL.flatMap { URL(string:$0)?.host?.lowercased() } }
        for rule in rules {
            let domain = hosts.contains { host in rule.domains.contains { matches(host,$0) } }
            let titleHits = rule.terms.filter { containsTerm(title,$0) }.count
            let bodyHits = rule.terms.filter { containsTerm(body,$0) }.count
            // Strong domain evidence or meaningful phrases only, not generic words.
            let score = (domain ? 100 : 0) + min(titleHits,3)*20 + min(bodyHits,3)*8
            if score > 0 { scores[rule.name] = score }
        }
        // Google has many distinct products. Recognize the search surface,
        // without labeling Docs, Drive or other services as Search.
        if parts.contains(where: { part in
            guard let raw = part.sourceURL, let url = URL(string:raw),
                  let host = url.host?.lowercased() else { return false }
            let google = ["google.com","google.com.sg","google.co.jp","google.co.uk","google.com.hk","google.com.tw","google.de","google.fr","google.ca","google.com.au","google.co.kr"].contains { host == $0 || host == "www." + $0 }
            return google && (url.path.isEmpty || url.path == "/" || url.path == "/search")
        }) { scores["Search"] = 100 }
        if hosts.contains(where: { $0 == "localhost" || $0 == "127.0.0.1" || $0 == "::1" || $0 == "[::1]" }) {
            scores["Local Project"] = 100
        }
        if parts.contains(where: { $0.image != nil || $0.captureMode == "viewport" }) { scores["Image"] = 60 }
        for name in existingTags where name.count >= 3 && containsTerm(title,name.lowercased()) {
            scores[name] = max(scores[name] ?? 0, 6)
        }
        // A real browser capture with no stronger evidence can be labeled
        // Web. Never manufacture another recommendation after a user has
        // rejected every meaningful candidate or already applied a label.
        if scores.isEmpty && note.tags.isEmpty && dismissed.isEmpty &&
            parts.contains(where: { part in
                guard let mode = part.captureMode, ["page","selection","answer"].contains(mode),
                      let raw = part.sourceURL, let url = URL(string:raw) else { return false }
                return ["http","https"].contains(url.scheme?.lowercased() ?? "") && url.host != nil
            }) {
            scores["Web"] = 1
        }
        let existing = Dictionary(existingTags.map { (TagColor.key($0),$0) },uniquingKeysWith:{ first,_ in first })
        var seen = excluded
        return Array(scores.sorted { lhs,rhs in
            lhs.value == rhs.value ? lhs.key < rhs.key : lhs.value > rhs.value
        }.compactMap { pair -> String? in
            let key = TagColor.key(pair.key)
            guard seen.insert(key).inserted else { return nil }
            return existing[key] ?? pair.key
        }.prefix(5))
    }
}
