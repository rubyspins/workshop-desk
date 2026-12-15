# Proves the harness exits nonzero on a failing assertion. bin/acceptance --self-test runs
# only this file and succeeds when *this* run fails.
require "minitest/autorun"

class DeliberateFailureTest < Minitest::Test
  def test_this_must_fail
    assert_equal 1, 2, "deliberate failure: the harness must report this and exit nonzero"
  end
end
