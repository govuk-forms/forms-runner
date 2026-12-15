require "rails_helper"

RSpec.describe WebhookSubmissionService do
  subject(:service) { described_class.new(submission:, delivery:) }

  let(:submission) { build :submission }
  let(:delivery) { build :delivery, delivery_method: "webhook", formats: %w[json], webhook_url: }
  let(:webhook_url) { "https://example.com/webhook" }

  describe "#submit" do
    it "raises an error because sending to webhooks is not implemented yet" do
      expect { service.submit }.to raise_error(StandardError, "Sending submissions to webhooks is not implemented yet")
    end

    context "when the delivery has no webhook URL" do
      let(:webhook_url) { nil }

      it "raises an error" do
        expect { service.submit }.to raise_error(StandardError, "Webhook URL is not set")
      end
    end
  end
end
