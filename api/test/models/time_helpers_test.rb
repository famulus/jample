require "test_helper"

class TimeHelpersTest < ActiveSupport::TestCase
  include TimeHelpers

  test "converts seconds.fraction strings to milliseconds" do
    assert_equal 12345.0, sec_dot_milli_to_milli("12.345")
    assert_equal 0.0, sec_dot_milli_to_milli("0.000")
    assert_equal 1500.0, sec_dot_milli_to_milli("1.5")
  end

  test "raises ArgumentError on anything else" do
    [nil, "", "12", "abc", "1.2.3", "-1.5", "1.5\n2.5"].each do |bad|
      assert_raises(ArgumentError, "expected #{bad.inspect} to raise") { sec_dot_milli_to_milli(bad) }
    end
  end

  test "Voice includes it; it is no longer mixed into every object" do
    assert Voice.new.respond_to?(:sec_dot_milli_to_milli, true)
    refute Object.new.respond_to?(:sec_dot_milli_to_milli, true)
  end
end
