class Merchant < ApplicationRecord
  TYPES = %w[FamilyMerchant ProviderMerchant].freeze

  has_many :transactions, dependent: :nullify

  validates :name, presence: true
  validates :type, inclusion: { in: TYPES }

  scope :alphabetically, -> { order(:name) }

  LEGACY_LOGO_HOST = "logo.synthfinance.com".freeze

  # The stored logo (e.g. from Plaid), else one built from the merchant's
  # website. Old Synth logo URLs no longer load, so they're rebuilt too.
  def display_logo_url
    return logo_url if logo_url.present? && !logo_url.include?(LEGACY_LOGO_HOST)

    LogoUrl.for_domain(website_url.presence || logo_url.to_s.split("#{LEGACY_LOGO_HOST}/").last)
  end
end
