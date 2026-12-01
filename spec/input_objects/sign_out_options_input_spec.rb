require "rails_helper"

RSpec.describe SignOutOptionsInput do
  let(:input) { described_class.new(sign_out_options: "overwrite") }

  describe "validations" do
    it "is valid with valid attributes" do
      expect(input).to be_valid
    end

    it "is valid with each of the radio options offered" do
      described_class::OPTIONS.each do |value|
        input.sign_out_options = value
        expect(input).to be_valid, "expected #{value} to be valid"
      end
    end

    it "is not valid without a sign_out_options choice" do
      input.sign_out_options = nil
      expect(input).not_to be_valid
      expect(input.errors[:sign_out_options]).to include(I18n.t("activemodel.errors.models.sign_out_options_input.attributes.sign_out_options.blank"))
    end

    it "is not valid with an invalid sign_out_options choice" do
      input.sign_out_options = "invalid"
      expect(input).not_to be_valid
      expect(input.errors[:sign_out_options]).to include(I18n.t("activemodel.errors.models.sign_out_options_input.attributes.sign_out_options.inclusion"))
    end
  end

  describe "#overwrite?" do
    it 'returns true when sign_out_options is "overwrite"' do
      expect(described_class.new(sign_out_options: "overwrite").overwrite?).to be true
    end

    it "returns false otherwise" do
      expect(described_class.new(sign_out_options: "continue_filling_in").overwrite?).to be false
    end
  end

  describe "#continue_filling_in?" do
    it 'returns true when sign_out_options is "continue_filling_in"' do
      expect(described_class.new(sign_out_options: "continue_filling_in").continue_filling_in?).to be true
    end

    it "returns false otherwise" do
      expect(described_class.new(sign_out_options: "overwrite").continue_filling_in?).to be false
    end
  end

  describe "#sign_out_without_saving?" do
    it 'returns true when sign_out_options is "sign_out_without_saving"' do
      expect(described_class.new(sign_out_options: "sign_out_without_saving").sign_out_without_saving?).to be true
    end

    it "returns false otherwise" do
      expect(described_class.new(sign_out_options: "overwrite").sign_out_without_saving?).to be false
    end
  end
end
