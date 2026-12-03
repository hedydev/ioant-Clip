import re

def style_pro_html(html):
    # Only replace existing pricing navigation labels, not legal/feature prose.
    def nav(match):
        block=match.group(0)
        return re.sub(r'(<a\b)([^>]*\bhref="(?:/[^"/]+)?/pricing\.html"[^>]*>)([^<]*)(</a>)', lambda m: (
            m.group(1)+m.group(2)+m.group(3)+m.group(4) if 'class="pro-entry"' in m.group(2) else
            m.group(1)+' class="pro-entry"'+m.group(2)+'💎 Pro'+m.group(4)), block)
    html=re.sub(r'<(?:header|footer)\b[^>]*>[\s\S]*?</(?:header|footer)>',nav,html)
    # The pricing card is informational; do not invent a working purchase CTA.
    html=re.sub(r'(<article class="card pro">\s*<span class="state">)(?!💎 )',r'\g<1>💎 ',html)
    return html
