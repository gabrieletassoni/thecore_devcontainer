Gem::Specification.new do |s|
  s.name = "atom_b"; s.version = File.read(File.join(__dir__, "VERSION")).strip
  s.summary = "PROTOTYPE #86 atom_b"; s.authors = ["proto"]; s.files = ["lib/atom_b.rb", "VERSION"]
  s.add_dependency "atom_a", "~> 1.0"
end
