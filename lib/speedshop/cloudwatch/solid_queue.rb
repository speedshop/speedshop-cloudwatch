# frozen_string_literal: true

require "speedshop/cloudwatch/observations"

module Speedshop
  module Cloudwatch
    class SolidQueue
      class << self
        attr_accessor :supervisor

        def setup_lifecycle_hooks
          ::SolidQueue.on_start do |supervisor|
            Speedshop::Cloudwatch::SolidQueue.supervisor = supervisor
            Speedshop::Cloudwatch.configure do |c|
              c.collectors << :solid_queue unless c.collectors.include?(:solid_queue)
            end
            Speedshop::Cloudwatch.start!
          end

          ::SolidQueue.on_exit { |supervisor| Speedshop::Cloudwatch.stop! if supervisor.standalone? }
        end
      end

      def collect
        supervisor = self.class.supervisor
        return unless supervisor&.pid == ::Process.pid

        enabled_metrics = Config.instance.metrics[:solid_queue]
        return if enabled_metrics.nil? || enabled_metrics.empty?

        observations = ::SolidQueue::Record.connection_pool.with_connection do
          Observations::SolidQueue.collect(
            supervisor_id: supervisor.process_id,
            solid_queue_queues: Config.instance.solid_queue_queues,
            metrics: enabled_metrics
          )
        end
        observations.each do |observation|
          metric_mapper.report(
            metric: observation[:metric],
            value: observation[:value],
            dimensions: observation[:dimensions] || {},
            integration: :solid_queue
          )
        end
      rescue => e
        Speedshop::Cloudwatch.log_error("Failed to collect Solid Queue metrics: #{e.message}", e)
      end

      private

      def metric_mapper
        Speedshop::Cloudwatch.metric_mapper
      end
    end
  end
end

ActiveSupport.on_load(:solid_queue) { Speedshop::Cloudwatch::SolidQueue.setup_lifecycle_hooks } if defined?(ActiveSupport)
