# kramdown-oracle.rb — at test time only: Jekyll's own Markdown converter, with the options the IG
# Publisher gives it, writes the expected HTML of every text of markdown-corpus.json.
#
#   ruby kramdown-oracle.rb markdown-corpus.json            # each case's "html" written again
#   ruby kramdown-oracle.rb markdown-corpus.json NAME FILE…  # cases added: NAME/<file> with FILE's text
#
# The IG Publisher writes the only configuration Jekyll reads; its kramdown part is
# kramdown-config.yml here. Needs Jekyll 4.4.1 (kramdown 2.6.1, kramdown-parser-gfm 1.1.0,
# Rouge 4.7.0); nothing else in this repository runs Ruby.
require "jekyll"
require "json"
require "tmpdir"
conf = Jekyll.configuration({"config" => File.join(__dir__, "kramdown-config.yml"),
                             "safe" => true, "quiet" => true, "source" => Dir.tmpdir,
                             "destination" => File.join(Dir.tmpdir, "kramdown-oracle-out")})
site = Jekyll::Site.new(conf)
conv = site.find_converter_instance(Jekyll::Converters::Markdown)
path = ARGV.shift
cases = JSON.parse(File.read(path))
unless ARGV.empty?
  prefix = ARGV.shift
  ARGV.each { |f| cases << {"name" => "#{prefix}/#{File.basename(f, '.*')}", "text" => File.read(f)} }
end
cases.each { |c| c["html"] = conv.convert(c["text"]) }
File.write(path, JSON.pretty_generate(cases))
