require "test_helper"

class SyncAllFamiliesJobTest < ActiveJob::TestCase
  test "syncs families with active accounts and skips families without" do
    assert families(:dylan_family).accounts.active.any?
    assert families(:empty).accounts.active.none?

    assert_difference -> { families(:dylan_family).syncs.count } => 1, -> { families(:empty).syncs.count } => 0 do
      SyncAllFamiliesJob.perform_now
    end
  end
end
