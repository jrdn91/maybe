# Periodically syncs every family that has active accounts, so linked
# accounts stay current without a manual "Sync" click.
#
# Plaid webhooks still trigger syncs as soon as new data is available, but
# webhooks only arrive when Plaid can reach this server over the public
# internet, which is often not the case for self-hosted setups.
class SyncAllFamiliesJob < ApplicationJob
  queue_as :scheduled

  def perform
    Family.joins(:accounts).merge(Account.active).distinct.find_each(&:sync_later)
  end
end
