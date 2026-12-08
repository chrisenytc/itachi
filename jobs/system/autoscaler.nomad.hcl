# Do not submit this file.
#
# Application and payment pools scale with the Auto Scaling target-tracking
# policies in the compute module. The control plane is a fixed three nodes
# and must not be scaled on CPU.
#
# The previous job was not a valid Nomad job: it interpolated
# var.autoscaler_cpu_threshold, which Nomad does not define, and it assumed a
# container could use the instance role. Instance metadata hop limit is 1, so
# a container cannot reach the metadata service. A scaler that cannot see the
# group it is supposed to change is worse than the built-in policy.
#
# If a later Nomad version and a tested plugin can scale both Regional groups
# without widening the hop limit, add that job in a new file and delete this
# note. Until then, leave the Auto Scaling policies as the scaler.
