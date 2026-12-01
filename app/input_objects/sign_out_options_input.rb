class SignOutOptionsInput
  include ActiveModel::Model

  attr_accessor :sign_out_options

  OPTIONS = %w[overwrite continue_filling_in sign_out_without_saving].freeze

  validates :sign_out_options, presence: true, inclusion: { in: OPTIONS }

  def overwrite?
    sign_out_options == "overwrite"
  end

  def continue_filling_in?
    sign_out_options == "continue_filling_in"
  end

  def sign_out_without_saving?
    sign_out_options == "sign_out_without_saving"
  end
end
