# Builds image URLs for company and ticker logos.
#
# With LOGO_DEV_PUBLISHABLE_KEY set, logos come from logo.dev (its publishable
# "pk_" key is meant to appear in image URLs in the browser). Without it,
# company logos fall back to Google's favicon service and tickers get no logo.
module LogoUrl
  SIZE = 128

  module_function

  def for_domain(domain_or_url)
    domain = normalize_domain(domain_or_url)
    return nil if domain.blank?

    if logo_dev_token
      logo_dev_url(domain)
    else
      "https://www.google.com/s2/favicons?#{{ domain: domain, sz: SIZE }.to_query}"
    end
  end

  def for_ticker(ticker)
    return nil if ticker.blank? || logo_dev_token.nil?

    logo_dev_url("ticker/#{ERB::Util.url_encode(ticker.to_s.upcase)}")
  end

  def logo_dev_token
    ENV["LOGO_DEV_PUBLISHABLE_KEY"].presence
  end

  # Accepts "chase.com", "www.chase.com" or "https://www.chase.com/personal".
  def normalize_domain(value)
    value = value.to_s.strip
    return nil if value.blank?

    value = "https://#{value}" unless value.match?(%r{\A[a-z][a-z0-9+.-]*://}i)
    URI.parse(value).host&.downcase&.delete_prefix("www.")
  rescue URI::InvalidURIError
    nil
  end

  def logo_dev_url(path)
    query = { token: logo_dev_token, size: SIZE, format: "png", retina: true }.to_query
    "https://img.logo.dev/#{path}?#{query}"
  end
end
