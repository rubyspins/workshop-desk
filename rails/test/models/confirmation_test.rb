require "test_helper"

class ConfirmationTest < ActiveSupport::TestCase
  test "pending scope" do
    assert_empty Confirmation.pending
  end
end
