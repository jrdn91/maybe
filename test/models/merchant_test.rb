require "test_helper"

class MerchantTest < ActiveSupport::TestCase
  test "keeps a working stored logo" do
    merchant = Merchant.new(logo_url: "https://plaid-merchant-logos.plaid.com/x.png", website_url: "x.com")
    assert_equal "https://plaid-merchant-logos.plaid.com/x.png", merchant.display_logo_url
  end

  test "rebuilds old Synth logos and missing logos from the domain" do
    with_env_overrides LOGO_DEV_PUBLISHABLE_KEY: nil do
      expected = "https://www.google.com/s2/favicons?domain=chipotle.com&sz=128"

      assert_equal expected, Merchant.new(logo_url: "https://logo.synthfinance.com/chipotle.com").display_logo_url
      assert_equal expected, Merchant.new(website_url: "chipotle.com").display_logo_url
      assert_nil Merchant.new.display_logo_url
    end
  end
end
