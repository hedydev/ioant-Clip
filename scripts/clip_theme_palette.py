"""Only recolor recognized theme hex values in CSS and HTML style blocks."""
import re
PALETTE={
  "#f8faf9": "#faf8fd",
  "#f3f6f4": "#f4f0fa",
  "#20372d": "#332941",
  "#516159": "#5c5369",
  "#6b7a72": "#756b82",
  "#e3eae6": "#e7e1ef",
  "#eaf2ed": "#eee8f8",
  "#367851": "#6c4aa1",
  "#315844": "#573a87",
  "#a6b4a9": "#b9a9ce",
  "#dce8e0": "#e0d5ef",
  "#31563d": "#63438e",
  "#e7f0e5": "#eee7f9",
  "#dfe8e2": "#e4dbee",
  "#34684f": "#6c4aa1",
  "#d4ded8": "#dcd2e8",
  "#315442": "#5e4386",
  "#eef5f0": "#f1ebfa",
  "#f0f6f2": "#f0eaf9",
  "#f2f6f3": "#f4f0fa",
  "#617169": "#6c6278",
  "#467e62": "#6c4aa1",
  "#19221e": "#282431",
  "#222e28": "#302a3a",
  "#e5ede8": "#eeebf5",
  "#b4c3ba": "#c4bbd0",
  "#3a4940": "#494052",
  "#9dceb0": "#c9b2f0",
  "#293a31": "#3b304d",
  "#f9f4e7": "#faf8fd",
  "#2463b5": "#6c4aa1",
  "#e8f0ff": "#eee8f8",
  "#8cbcff": "#c9b2f0",
  "#263c56": "#3b304d"
}
def recolor_css(source):
    return re.sub(r"#[0-9a-fA-F]{6}\b",lambda m:PALETTE.get(m[0].lower(),m[0]),source)
def recolor_html(source):
    source=re.sub(r"<style\b[^>]*>.*?</style>",lambda m:recolor_css(m[0]),source,flags=re.S)
    return re.sub(r'(<meta\b[^>]*name="theme-color"[^>]*content=")(#[0-9a-fA-F]{6})(")',lambda m:m[1]+recolor_css(m[2])+m[3],source)
