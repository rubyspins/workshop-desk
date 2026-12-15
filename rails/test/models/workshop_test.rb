require "test_helper"

class WorkshopTest < ActiveSupport::TestCase
  include ActionDispatch::TestProcess::FixtureFile
  test "validations" do
    workshop = Workshop.new(title: "", starts_at: nil, capacity: 0)
    assert_not workshop.valid?
    assert_equal %i[title starts_at capacity].sort, workshop.errors.attribute_names.sort
  end

  test "capacity cannot drop below bookings" do
    workshop = workshops(:full)
    workshop.capacity = 0
    assert_not workshop.valid?
    assert_includes workshop.errors[:capacity], "must be in 1..500"
  end

  test "rejects a poster that is not an image" do
    workshop = Workshop.new(title: "x", starts_at: 1.day.from_now, capacity: 1,
                            poster: fixture_file_upload("not-an-image.png", "image/png"))
    assert_not workshop.valid?
    assert_includes workshop.errors[:poster], "must be a PNG or JPEG image"
  end

  test "remaining and bookable" do
    assert_equal 0, workshops(:full).remaining
    assert workshops(:one_seat).bookable?
    assert_not workshops(:past).bookable?
  end
end
