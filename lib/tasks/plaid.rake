namespace :plaid do
  desc "Point every linked Plaid item at the webhook URL from PLAID_WEBHOOKS_BASE_URL"
  task update_webhooks: :environment do
    abort "Set PLAID_WEBHOOKS_BASE_URL first" unless ENV["PLAID_WEBHOOKS_BASE_URL"].present?

    PlaidItem.active.find_each do |item|
      item.update_webhook!
      puts "Updated #{item.name} -> #{PlaidItem.webhooks_url_for(item.plaid_region)}"
    rescue => e
      puts "Failed #{item.name}: #{e.message}"
    end
  end
end
