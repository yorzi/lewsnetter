# frozen_string_literal: true

# The Dockerfile precompiles assets before any instance credentials are available.
if Rails.env.production? && !ENV.key?("SECRET_KEY_BASE_DUMMY")
  module LabOperatorOnly
    OPERATOR_ID = Integer(ENV.fetch("LEWSNETTER_LAB_OPERATOR_ID"), 10)
    OPERATOR_EMAIL = ENV.fetch("LEWSNETTER_LAB_OPERATOR_EMAIL").strip.downcase
    raise ArgumentError, "Invalid lab operator configuration" unless OPERATOR_ID.positive? && OPERATOR_EMAIL.include?("@")

    module UserPolicy
      def active_for_authentication?
        lab_operator? && super
      end

      private

      def lab_operator?
        persisted? && id == OPERATOR_ID && platform_agent_of_id.nil? && email.to_s.strip.downcase == OPERATOR_EMAIL
      end

      # Bullet Train provisions a generated principal for OAuth clients. It can
      # be saved without acquiring login or bearer-token access.
      def lab_internal_principal?
        id != OPERATOR_ID && platform_agent_of_id.present? &&
          email.to_s.match?(/\Anoreply\+[0-9a-f]{32}@bullettrain\.co\z/)
      end

      def validate_lab_operator
        errors.add(:base, "This instance is limited to its existing operator") unless lab_operator? || lab_internal_principal?
      end

      def require_lab_operator
        throw :abort unless lab_operator? || lab_internal_principal?
      end
    end

    module TokenPolicy
      def accessible?
        resource_owner_id == OPERATOR_ID && super
      end
    end

    module InvitationPolicy
      extend ActiveSupport::Concern

      included do
        validate(on: :create) { errors.add(:base, "Invitations are disabled for this instance") }
        before_create { throw :abort }
      end
    end

    module InvitationControllerPolicy
      extend ActiveSupport::Concern

      included do
        prepend_before_action(only: %i[new create accept resend]) { head :forbidden }
      end
    end
  end

  Rails.application.config.to_prepare do
    unless User < LabOperatorOnly::UserPolicy
      User.prepend(LabOperatorOnly::UserPolicy)
      User.validate(:validate_lab_operator)
      User.before_save(:require_lab_operator)
    end

    [Doorkeeper::AccessToken, Platform::AccessToken].each { |model| model.prepend(LabOperatorOnly::TokenPolicy) }
    Invitation.include(LabOperatorOnly::InvitationPolicy)
    Account::InvitationsController.include(LabOperatorOnly::InvitationControllerPolicy)
  end
end
