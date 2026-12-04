require "test_helper"

class LogoUrlTest < ActiveSupport::TestCase
  test "uses logo.dev when a publishable key is set" do
    with_env_overrides LOGO_DEV_PUBLISHABLE_KEY: "pk_test" do
      url = LogoUrl.for_domain("https://www.Chase.com/personal")

      assert url.start_with?("https://img.logo.dev/chase.com?")
      assert_includes url, "token=pk_test"
      assert LogoUrl.for_ticker("aapl").start_with?("https://img.logo.dev/ticker/AAPL?")
    end
  end

  test "falls back to Google favicons for domains and nothing for tickers without a key" do
    with_env_overrides LOGO_DEV_PUBLISHABLE_KEY: nil do
      assert_equal "https://www.google.com/s2/favicons?domain=wellsfargo.com&sz=128",
        LogoUrl.for_domain("wellsfargo.com")
      assert_nil LogoUrl.for_ticker("AAPL")
    end
  end

  test "returns nil for blank or invalid domains" do
    assert_nil LogoUrl.for_domain(nil)
    assert_nil LogoUrl.for_domain("")
    assert_nil LogoUrl.for_domain("http://exa mple.com")
  end
end
