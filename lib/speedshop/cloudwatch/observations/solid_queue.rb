# frozen_string_literal: true

module Speedshop
  module Cloudwatch
    module Observations
      module SolidQueue
        PROCESS_METRICS = %i[Processes Workers Capacity Utilization].freeze
        QUEUE_METRICS = %i[QueueLatency QueueSize].freeze

        module_function

        def collect(supervisor_id:, solid_queue_queues: nil, metrics: PROCESS_METRICS + QUEUE_METRICS)
          enabled = metrics.map(&:to_sym)
          observations = []
          observations.concat(process_observations(supervisor_id, metrics: enabled)) if (enabled & PROCESS_METRICS).any?
          observations.concat(queue_observations(solid_queue_queues, metrics: enabled)) if (enabled & QUEUE_METRICS).any?
          observations
        end

        def process_observations(supervisor_id, metrics: PROCESS_METRICS)
          enabled = metrics.map(&:to_sym)
          return [] if (enabled & PROCESS_METRICS).empty?

          include_claimed = (enabled & %i[Workers Utilization]).any?
          processes = live_worker_processes(supervisor_id, include_claimed: include_claimed)
          return [] if processes.empty?

          observations = []
          observations << {metric: :Processes, value: processes.size} if enabled.include?(:Processes)
          observations << {metric: :Workers, value: processes.sum { |process| process.claimed_executions.size }} if enabled.include?(:Workers)
          observations << {metric: :Capacity, value: processes.sum { |process| pool_size(process).to_i }} if enabled.include?(:Capacity)

          if enabled.include?(:Utilization)
            utilization = avg_utilization(processes) * 100.0
            observations << {metric: :Utilization, value: utilization} unless utilization.nan?
          end

          observations
        end

        def queue_observations(solid_queue_queues, metrics: QUEUE_METRICS)
          enabled = metrics.map(&:to_sym)
          include_latency = enabled.include?(:QueueLatency)
          include_size = enabled.include?(:QueueSize)
          return [] unless include_latency || include_size

          queues_to_monitor(solid_queue_queues).flat_map do |queue|
            observations = []
            observations << {metric: :QueueLatency, value: queue.latency, dimensions: {QueueName: queue.name}} if include_latency
            observations << {metric: :QueueSize, value: queue.size, dimensions: {QueueName: queue.name}} if include_size
            observations
          end
        end

        def queues_to_monitor(solid_queue_queues)
          if solid_queue_queues.nil? || solid_queue_queues.empty?
            ::SolidQueue::Queue.all
          else
            solid_queue_queues.map { |name| ::SolidQueue::Queue.find_by_name(name) }
          end
        end

        def live_worker_processes(supervisor_id, include_claimed: true)
          scope = ::SolidQueue::Process.where(
            kind: "Worker",
            supervisor_id: supervisor_id,
            last_heartbeat_at: ::SolidQueue.process_alive_threshold.ago..
          )
          scope = scope.includes(:claimed_executions) if include_claimed
          scope.to_a
        end

        def avg_utilization(processes)
          utils = processes.filter_map do |process|
            size = pool_size(process).to_f
            next unless size > 0

            process.claimed_executions.size / size
          end
          utils.sum / utils.size.to_f
        end

        def pool_size(process)
          metadata = process.metadata || {}
          metadata["pool_size"] || metadata["thread_pool_size"]
        end
      end
    end
  end
end
