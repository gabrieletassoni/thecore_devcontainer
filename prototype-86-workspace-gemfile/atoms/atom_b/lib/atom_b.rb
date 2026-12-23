require "atom_a"
module AtomB
  ORIGIN = "local"
  def self.origin = "#{ORIGIN} #{File.read(File.join(__dir__, '..', 'VERSION')).strip}"
end
