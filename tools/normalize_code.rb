#!/usr/bin/env ruby
# frozen_string_literal: true

# Normaliza los fragmentos de codigo del EPUB de referencia.
#
# Uso:
#   bundle exec ruby tools/normalize_code.rb [--no-inline]
#
# --no-inline conserva el codigo inline como estaba (solo normaliza bloques).
#
# Genera:
#   build/  copia de trabajo del EPUB descomprimido
#   dist/   EPUB reempaquetado con el codigo resaltado
#
# El script siempre parte de unzipped/, asi que es idempotente.

require "fileutils"
require "nokogiri"
require "rouge"

ROOT = File.expand_path("..", __dir__)
SOURCE_DIR = File.join(ROOT, "unzipped")
BUILD_DIR = File.join(ROOT, "build")
DIST_DIR = File.join(ROOT, "dist")
EPUB_PATH = File.join(DIST_DIR, "Practical Lua Programming - Brynna Kevar (code).epub")

CODE_CSS = "css/code.css"
CODE_CSS_ITEM_ID = "p149"
NBSP = "\u00A0"
INLINE_CODE = !ARGV.include?("--no-inline")

SHELL_WORDS = %w[
  sudo apt apt-get dnf yum brew pacman git curl wget luarocks
  cd ls mkdir chmod chown tar unzip make npm node python pip vim nano cat echo export
  source lua luajit bash sh ln cp mv rm grep sed awk ssh scp
].freeze

LUA_HINT = /
  =|--|\b(?:local|function|if|then|else|elseif|end|for|while|repeat|until|
  return|require|print|do|in|not|and|or|nil|true|false)\b|["'{(\[]
/x

BASE_CSS = <<~CSS
  pre.code {
    font-family: "DejaVu Sans Mono", "Liberation Mono", Menlo, Consolas, "Courier New", monospace;
    font-size: 0.86em;
    line-height: 1.35;
    text-align: left;
    text-indent: 0;
    white-space: pre-wrap;
    overflow-wrap: break-word;
    word-wrap: break-word;
    hyphens: none;
    -webkit-hyphens: none;
    tab-size: 4;
    background-color: #f6f8fa;
    border-left: 3px solid #d0d7de;
    margin: 1em 0;
    padding: 0.6em 0.8em;
  }

  pre.code code {
    font-family: inherit;
    font-size: inherit;
    color: inherit;
    background: none;
    border: 0;
    padding: 0;
  }

  code {
    font-family: "DejaVu Sans Mono", "Liberation Mono", Menlo, Consolas, "Courier New", monospace;
    font-size: 0.9em;
    background-color: #f2f2f2;
    padding: 0 0.15em;
    border-radius: 2px;
  }
CSS

def main
  reset_build
  styles = load_styles
  stats = transform_xhtml(styles)
  write_css
  update_opf
  package
  report(stats)
end

def reset_build
  FileUtils.rm_rf(BUILD_DIR)
  FileUtils.mkdir_p(BUILD_DIR)
  FileUtils.cp_r(File.join(SOURCE_DIR, "."), BUILD_DIR)
  FileUtils.mkdir_p(DIST_DIR)
end

def load_styles
  Dir.glob(File.join(BUILD_DIR, "OEBPS/css/*.css")).each_with_object({}) do |path, styles|
    File.read(path).scan(/\.(class-[\w-]+)\s*\{([^}]*)\}/m) do |name, body|
      entry = (styles[name] ||= {})
      entry[:background] = css_value(body, "background-color")
      entry[:weight] = css_value(body, "font-weight")
      entry[:size] = css_value(body, "font-size")
    end
  end
end

def css_value(body, property)
  match = body.match(/#{Regexp.escape(property)}\s*:\s*([^;]+);/)
  match && match[1].strip.downcase
end

def inline_code_classes(styles)
  styles.select { |_, props| props[:weight] == "bold" && props[:size] == "1.0rem" }.keys
end

def transform_xhtml(styles)
  inline_classes = inline_code_classes(styles)
  stats = { files: 0, blocks: 0, lines: 0, inline: 0 }

  Dir.glob(File.join(BUILD_DIR, "OEBPS/xhtml/*.xhtml")).sort.each do |path|
    stats[:files] += 1
    process_xhtml(path, styles, inline_classes, stats)
  end

  stats
end

def process_xhtml(path, styles, inline_classes, stats)
  doc = parse_xml(path)
  transform_blocks(doc, styles, stats)
  stats[:inline] += convert_inline_code(doc, inline_classes) if INLINE_CODE
  add_stylesheet(doc)
  save_xml(doc, path)
end

def transform_blocks(doc, styles, stats)
  code_blocks(doc, styles).each do |block|
    lines = block_lines(block)
    replace_block(block, lines, detect_language(lines), doc)
    stats[:blocks] += 1
    stats[:lines] += lines.length
  end
end

def code_blocks(doc, styles)
  candidates = doc.xpath("//*[local-name()='div']").select { |node| code_block?(node, styles) }
  candidates.reject { |node| candidates.include?(node.parent) }
end

def code_block?(node, styles)
  code_block_shape?(node) && block_background?(node, styles)
end

def code_block_shape?(node)
  node.name == "div" && div_lines?(node) && only_divs_and_spans?(node)
end

def div_lines?(node)
  children = node.element_children
  return false if children.empty?
  return false unless children.all? { |child| child.name == "div" }
  return false unless whitespace_only?(node)

  children.all? { |child| whitespace_only?(child) }
end

def only_divs_and_spans?(node)
  return false if node.xpath(".//*[local-name()='span']").empty?

  node.xpath(".//*").all? { |desc| %w[div span].include?(desc.name) }
end

def block_background?(node, styles)
  background?(node, styles) || node.element_children.any? { |child| background?(child, styles) }
end

def whitespace_only?(node)
  node.children.all? { |child| !child.text? || child.text.strip.empty? }
end

def background?(node, styles)
  node["class"].to_s.split.any? do |name|
    background = styles.dig(name, :background)
    background && !%w[transparent none].include?(background)
  end
end

def block_lines(block)
  block.element_children.map do |line|
    line.text.tr(NBSP, " ").sub(/\s+\z/, "")
  end
end

def detect_language(lines)
  return "bash" if shell_lines?(lines)

  lines.join("\n").match?(LUA_HINT) ? "lua" : "console"
end

def shell_lines?(lines)
  lines.any? do |line|
    stripped = line.strip
    stripped.start_with?("$ ", "# ") ||
      SHELL_WORDS.any? { |word| stripped.start_with?("#{word} ") }
  end
end

def replace_block(block, lines, language, doc)
  pre = build_element(doc, "pre", "class" => "code", "id" => block["id"])
  code = build_element(doc, "code", "class" => "language-#{language}")
  append_highlighted(code, lines, language, doc)
  pre.add_child(code)

  raise "texto alterado en el bloque #{block['id'].inspect}" unless pre.text == lines.join("\n")

  block.replace(pre)
end

def build_element(doc, name, attributes = {})
  node = Nokogiri::XML::Node.new(name, doc)
  node.namespace = doc.root.namespace
  attributes.each { |key, value| node[key] = value if value }
  node
end

def append_highlighted(code, lines, language, doc)
  source = lines.join("\n")
  lexer = Rouge::Lexer.find(language) || Rouge::Lexers::PlainText.new
  html = Rouge::Formatters::HTML.new.format(lexer.lex(source)).sub(/\n\z/, "")
  Nokogiri::XML::DocumentFragment.new(doc, html).children.each { |child| code.add_child(child) }
end

def convert_inline_code(doc, inline_classes)
  count = 0
  doc.xpath("//*[local-name()='span']").each do |span|
    next if (span["class"].to_s.split & inline_classes).empty?
    next unless inline_code_text?(span.text)

    replace_span_with_code(doc, span)
    count += 1
  end
  count
end

def replace_span_with_code(doc, span)
  code = build_element(doc, "code", "id" => span["id"])
  code.content = span.text
  span.replace(code)
end

def inline_code_text?(text)
  return false if text.empty? || text.length > 40 || text.match?(/\s/)

  text.match?(%r{\A[\w.:#%+\-*/=<>&|~^\[\]()"'\\{},]+\z})
end

def add_stylesheet(doc)
  head = doc.at_xpath("//*[local-name()='head']")
  return if head.nil?
  return if head.xpath(".//*[local-name()='link']").any? { |link| link["href"].to_s.end_with?(CODE_CSS) }

  link = build_element(doc, "link", "rel" => "stylesheet", "type" => "text/css", "href" => "../#{CODE_CSS}")
  head.add_child(link)
end

def write_css
  path = File.join(BUILD_DIR, "OEBPS", CODE_CSS)
  FileUtils.mkdir_p(File.dirname(path))
  theme = Rouge::Themes::Github.new(scope: "pre.code").render.lines.reject { |line| line.include?(" table ") }
  File.write(path, "#{theme.join}\n#{BASE_CSS}")
end

def update_opf
  path = File.join(BUILD_DIR, "OEBPS/opf.opf")
  doc = parse_xml(path)
  manifest = doc.at_xpath("//*[local-name()='manifest']")
  add_manifest_item(manifest, doc) if manifest
  touch_modified(doc)
  save_xml(doc, path)
end

def add_manifest_item(manifest, doc)
  items = manifest.xpath(".//*[local-name()='item']")
  return if items.any? { |item| item["href"] == CODE_CSS }

  item = Nokogiri::XML::Node.new("item", doc)
  item.namespace = manifest.namespace
  item["href"] = CODE_CSS
  item["id"] = CODE_CSS_ITEM_ID
  item["media-type"] = "text/css"
  manifest.add_child(item)
end

def touch_modified(doc)
  meta = doc.at_xpath("//*[local-name()='meta'][@property='dcterms:modified']")
  meta.content = Time.now.utc.strftime("%Y-%m-%dT%H:%M:%SZ") if meta
end

def parse_xml(path)
  Nokogiri::XML(File.read(path), &:strict)
end

def save_xml(doc, path)
  options = Nokogiri::XML::Node::SaveOptions::AS_XML |
            Nokogiri::XML::Node::SaveOptions::NO_DECLARATION
  File.write(path, doc.to_xml(save_with: options))
end

def package
  FileUtils.rm_f(EPUB_PATH)
  Dir.chdir(BUILD_DIR) do
    system("zip", "-q", "-X0", EPUB_PATH, "mimetype", exception: true)
    system("zip", "-q", "-Xr9D", EPUB_PATH, "META-INF", "OEBPS", exception: true)
  end
end

def report(stats)
  puts "Archivos XHTML procesados: #{stats[:files]}"
  puts "Bloques de codigo:         #{stats[:blocks]} (#{stats[:lines]} lineas)"
  puts "Fragmentos inline:         #{stats[:inline]}"
  puts "CSS:                       OEBPS/#{CODE_CSS}"
  puts "EPUB:                      #{EPUB_PATH}"
end

main if $PROGRAM_NAME == __FILE__
