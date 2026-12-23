require "test_helper"

class AtomsTest < ActiveSupport::TestCase
  test "reports where the ATOMs come from" do
    $stdout.puts "\n[host] atom_a=#{AtomA.origin} atom_b=#{AtomB.origin}"
    assert AtomB.origin
  end
end
