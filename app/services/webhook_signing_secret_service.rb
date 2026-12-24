# Generates the secret used to sign requests to a webhook, in the Standard Webhooks format (https://www.standardwebhooks.com/).
#
# The secret is an HMAC that KMS generates from the webhook's endpoint ID and secret version, using a key that never leaves KMS.
# forms-admin generates the same secret to show to the form's owner, so neither app stores or sends it.
#
# forms-admin must build the message in exactly the same way, or the secrets won't match.
class WebhookSigningSecretService
  REGION = "eu-west-2".freeze
  MAC_ALGORITHM = "HMAC_SHA_256".freeze
  SECRET_PREFIX = "whsec_".freeze

  def initialize(endpoint_id:, version:)
    raise ArgumentError, "endpoint_id must be present" if endpoint_id.blank?
    raise ArgumentError, "version must be a positive integer" unless version.is_a?(Integer) && version.positive?

    @endpoint_id = endpoint_id
    @version = version
  end

  def signing_secret
    "#{SECRET_PREFIX}#{Base64.strict_encode64(mac)}"
  end

private

  def mac
    kms_client.generate_mac(
      key_id: Settings.aws.webhook_signing_kms_key_id,
      mac_algorithm: MAC_ALGORITHM,
      message:,
    ).mac
  end

  def message
    "v#{@version}:#{@endpoint_id}"
  end

  def kms_client
    Aws::KMS::Client.new(region: REGION)
  end
end
