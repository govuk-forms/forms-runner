require "rails_helper"

RSpec.describe WebhookClient do
  subject(:client) { described_class.new(url:, signing_secret:) }

  let(:url) { "https://example.com/webhook" }
  let(:signing_secret) { "whsec_#{Base64.strict_encode64('k' * 32)}" }
  let(:body) { { foo: "bar" }.to_json }
  let(:message_id) { "msg_#{SecureRandom.uuid}" }
  let(:resolved_ip_addresses) { %w[93.184.215.14] }

  before do
    allow(Resolv).to receive(:getaddresses).and_return(resolved_ip_addresses)
  end

  describe "#post" do
    context "when the webhook responds with a 2xx status" do
      before do
        stub_request(:post, url).to_return(status: 200)
      end

      it "sends the body to the URL with the webhook headers" do
        freeze_time do
          client.post(body:, message_id:)

          expect(WebMock).to have_requested(:post, url).with(
            body:,
            headers: {
              "Content-Type" => "application/json",
              "Accept-Encoding" => "identity",
              "webhook-id" => message_id,
              "webhook-timestamp" => Time.current.to_i.to_s,
              "webhook-signature" => /\Av1,[A-Za-z0-9+\/]{43}=\z/,
            },
          ).once
        end
      end

      it "signs the message ID, timestamp and body with the signing secret" do
        freeze_time do
          client.post(body:, message_id:)

          signed_content = "#{message_id}.#{Time.current.to_i}.#{body}"
          expected_signature = "v1,#{Base64.strict_encode64(OpenSSL::HMAC.digest('SHA256', 'k' * 32, signed_content))}"
          expect(WebMock).to have_requested(:post, url).with(headers: { "webhook-signature" => expected_signature })
        end
      end

      # The example from the Standard Webhooks specification, so receivers can verify requests with its libraries
      context "with the Standard Webhooks example" do
        let(:signing_secret) { "whsec_MfKQ9r8GKYqrTwjUPD8ILPZIo2LaLaSw" }
        let(:message_id) { "msg_p5jXN8AQM9LWM0D4loKWxJek" }
        let(:body) { '{"test": 2432232314}' }

        it "sends the expected signature" do
          travel_to Time.zone.at(1_614_265_330) do
            client.post(body:, message_id:)
          end

          expect(WebMock).to have_requested(:post, url).with(
            headers: {
              "webhook-timestamp" => "1614265330",
              "webhook-signature" => "v1,g0hM9SsE+OTPJTGt/tmIKtSyZlE3uFJELVlNIOLJ1OE=",
            },
          )
        end
      end

      it "returns the response" do
        expect(client.post(body:, message_id:).code).to eq("200")
      end

      it "requires TLS 1.3 and a certificate that is trusted and matches the hostname" do
        allow(Net::HTTP).to receive(:start).and_call_original

        client.post(body:, message_id:)

        expect(Net::HTTP).to have_received(:start).with(
          "example.com",
          443,
          nil,
          hash_including(
            use_ssl: true,
            min_version: OpenSSL::SSL::TLS1_3_VERSION,
            verify_mode: OpenSSL::SSL::VERIFY_PEER,
            verify_hostname: true,
          ),
        )
      end

      it "connects to the resolved address without a proxy" do
        allow(Net::HTTP).to receive(:start).and_call_original

        client.post(body:, message_id:)

        expect(Net::HTTP).to have_received(:start).with(
          "example.com",
          443,
          nil,
          hash_including(ipaddr: "93.184.215.14"),
        )
      end
    end

    context "when the webhook responds with a body" do
      before do
        stub_request(:post, url).to_return(status: 200, body: "x" * 100_000)
      end

      it "returns the response without keeping the body" do
        response = client.post(body:, message_id:)

        expect(response.code).to eq("200")
        expect(response.body).not_to be_a(String)
      end
    end

    context "when the hostname resolves to a disallowed address" do
      let(:resolved_ip_addresses) { %w[169.254.169.254] }

      it "raises a DisallowedAddressError without sending the request" do
        expect { client.post(body:, message_id:) }.to raise_error(WebhookClient::DisallowedAddressError, "Webhook request blocked: Hostname 'example.com' has no public ip addresses")
        expect(WebMock).not_to have_requested(:post, url)
      end
    end

    context "when the hostname can't be resolved" do
      let(:resolved_ip_addresses) { [] }

      it "raises a RequestError" do
        expect { client.post(body:, message_id:) }.to raise_error(WebhookClient::RequestError, "Webhook request failed: SsrfFilter::UnresolvedHostname: Could not resolve hostname 'example.com'")
      end
    end

    context "when the webhook takes longer than the overall timeout to respond" do
      before do
        stub_const("WebhookClient::TOTAL_TIMEOUT_SECONDS", 0.1)
        stub_request(:post, url).to_return do
          # The overall timeout interrupts this after 0.1 seconds
          sleep 1
          { status: 200 }
        end
      end

      it "raises a RequestError" do
        expect { client.post(body:, message_id:) }.to raise_error(WebhookClient::RequestError, "Webhook request took longer than 0.1 seconds") { |error|
          expect(error.response_status).to be_nil
        }
      end
    end

    context "when resolving the hostname takes longer than the overall timeout" do
      before do
        stub_const("WebhookClient::TOTAL_TIMEOUT_SECONDS", 0.1)
        allow(Resolv).to receive(:getaddresses) do
          # The overall timeout interrupts this after 0.1 seconds
          sleep 1
          %w[93.184.215.14]
        end
        stub_request(:post, url).to_return(status: 200)
      end

      it "raises a RequestError without sending the request" do
        expect { client.post(body:, message_id:) }.to raise_error(WebhookClient::RequestError, "Webhook request took longer than 0.1 seconds")
        expect(WebMock).not_to have_requested(:post, url)
      end
    end

    context "when the webhook responds with a 4xx status" do
      before do
        stub_request(:post, url).to_return(status: 400)
      end

      it "raises a RequestError with the response status" do
        expect { client.post(body:, message_id:) }.to raise_error(WebhookClient::RequestError, "Webhook responded with status 400") { |error|
          expect(error.response_status).to eq(400)
        }
      end
    end

    context "when the webhook responds with a 5xx status" do
      before do
        stub_request(:post, url).to_return(status: 503)
      end

      it "raises a RequestError with the response status" do
        expect { client.post(body:, message_id:) }.to raise_error(WebhookClient::RequestError, "Webhook responded with status 503") { |error|
          expect(error.response_status).to eq(503)
        }
      end
    end

    context "when the webhook responds with a redirect" do
      before do
        stub_request(:post, url).to_return(status: 301, headers: { "Location" => "https://example.com/elsewhere" })
      end

      it "does not follow the redirect and raises a RequestError" do
        expect { client.post(body:, message_id:) }.to raise_error(WebhookClient::RequestError, "Webhook responded with status 301")
        expect(WebMock).not_to have_requested(:post, "https://example.com/elsewhere")
      end
    end

    context "when the webhook request times out" do
      before do
        stub_request(:post, url).to_timeout
      end

      it "raises a RequestError" do
        expect { client.post(body:, message_id:) }.to raise_error(WebhookClient::RequestError, /Webhook request failed: Net::OpenTimeout/) { |error|
          expect(error.response_status).to be_nil
        }
      end
    end

    context "when the TLS connection fails" do
      before do
        stub_request(:post, url).to_raise(OpenSSL::SSL::SSLError.new("certificate verify failed (self-signed certificate)"))
      end

      it "raises a RequestError" do
        expect { client.post(body:, message_id:) }.to raise_error(WebhookClient::RequestError, "Webhook request failed: OpenSSL::SSL::SSLError: certificate verify failed (self-signed certificate)")
      end
    end

    context "when the webhook sends a malformed response" do
      before do
        stub_request(:post, url).to_raise(Net::HTTPBadResponse.new("wrong status line: \"garbage\""))
      end

      it "raises a RequestError" do
        expect { client.post(body:, message_id:) }.to raise_error(WebhookClient::RequestError, /Webhook request failed: Net::HTTPBadResponse/)
      end
    end

    context "when the webhook sends a malformed header" do
      before do
        stub_request(:post, url).to_raise(Net::HTTPHeaderSyntaxError.new("wrong Content-Length format"))
      end

      it "raises a RequestError" do
        expect { client.post(body:, message_id:) }.to raise_error(WebhookClient::RequestError, /Webhook request failed: Net::HTTPHeaderSyntaxError/)
      end
    end

    context "when the connection to the webhook is refused" do
      before do
        stub_request(:post, url).to_raise(Errno::ECONNREFUSED)
      end

      it "raises a RequestError" do
        expect { client.post(body:, message_id:) }.to raise_error(WebhookClient::RequestError, /Webhook request failed: Errno::ECONNREFUSED/)
      end
    end
  end

  context "when the signing secret doesn't start with whsec_" do
    let(:signing_secret) { Base64.strict_encode64("k" * 32) }

    it "raises an error" do
      expect { client }.to raise_error(ArgumentError, "Signing secret must start with whsec_")
    end
  end

  context "when the signing secret is missing" do
    let(:signing_secret) { nil }

    it "raises an error" do
      expect { client }.to raise_error(ArgumentError, "Signing secret must start with whsec_")
    end
  end

  context "when the URL uses HTTP" do
    let(:url) { "http://example.com/webhook" }

    it "raises an error" do
      expect { client }.to raise_error(ArgumentError, "Webhook URL must use HTTPS")
    end
  end
end
