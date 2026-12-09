export type Json =
  | string
  | number
  | boolean
  | null
  | { [key: string]: Json | undefined }
  | Json[]

export type Database = {
  // Allows to automatically instantiate createClient with right options
  // instead of createClient<Database, { PostgrestVersion: 'XX' }>(URL, KEY)
  __InternalSupabase: {
    PostgrestVersion: "14.18"
  }
  public: {
    Tables: {
      activity_logs: {
        Row: {
          active_minutes: number
          created_at: string
          distance_meters: number
          id: string
          logged_at: string
          screen_time_earned: number
          steps: number
          user_id: string
        }
        ComputedFields: never
        Insert: {
          active_minutes?: number
          created_at?: string
          distance_meters?: number
          id?: string
          logged_at?: string
          screen_time_earned?: number
          steps?: number
          user_id: string
        }
        Update: {
          active_minutes?: number
          created_at?: string
          distance_meters?: number
          id?: string
          logged_at?: string
          screen_time_earned?: number
          steps?: number
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "activity_logs_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      always_allowed_apps: {
        Row: {
          app_icon: string | null
          app_name: string
          category: string
          child_id: string
          created_at: string
          id: string
          parent_id: string
        }
        ComputedFields: never
        Insert: {
          app_icon?: string | null
          app_name: string
          category?: string
          child_id: string
          created_at?: string
          id?: string
          parent_id: string
        }
        Update: {
          app_icon?: string | null
          app_name?: string
          category?: string
          child_id?: string
          created_at?: string
          id?: string
          parent_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "always_allowed_apps_child_id_fkey"
            columns: ["child_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "always_allowed_apps_parent_id_fkey"
            columns: ["parent_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      app_limits: {
        Row: {
          app_icon: string | null
          app_name: string
          app_packages: string[]
          category: string
          child_id: string
          created_at: string
          daily_limit_minutes: number
          id: string
          is_enabled: boolean
          parent_id: string
        }
        ComputedFields: never
        Insert: {
          app_icon?: string | null
          app_name: string
          app_packages?: string[]
          category?: string
          child_id: string
          created_at?: string
          daily_limit_minutes?: number
          id?: string
          is_enabled?: boolean
          parent_id: string
        }
        Update: {
          app_icon?: string | null
          app_name?: string
          app_packages?: string[]
          category?: string
          child_id?: string
          created_at?: string
          daily_limit_minutes?: number
          id?: string
          is_enabled?: boolean
          parent_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "app_limits_child_id_fkey"
            columns: ["child_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "app_limits_parent_id_fkey"
            columns: ["parent_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      child_apps: {
        Row: {
          child_id: string
          icon: string | null
          label: string
          package_name: string
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          child_id: string
          icon?: string | null
          label: string
          package_name: string
          updated_at?: string
        }
        Update: {
          child_id?: string
          icon?: string | null
          label?: string
          package_name?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "child_apps_child_id_fkey"
            columns: ["child_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      child_devices: {
        Row: {
          bound_at: string
          child_id: string
          device_id: string
          last_seen_at: string
          platform: string
        }
        ComputedFields: never
        Insert: {
          bound_at?: string
          child_id: string
          device_id: string
          last_seen_at?: string
          platform: string
        }
        Update: {
          bound_at?: string
          child_id?: string
          device_id?: string
          last_seen_at?: string
          platform?: string
        }
        Relationships: [
          {
            foreignKeyName: "child_devices_child_id_fkey"
            columns: ["child_id"]
            isOneToOne: true
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      child_pairing_codes: {
        Row: {
          child_id: string
          code_hash: string
          consumed_at: string | null
          expires_at: string
        }
        ComputedFields: never
        Insert: {
          child_id: string
          code_hash: string
          consumed_at?: string | null
          expires_at: string
        }
        Update: {
          child_id?: string
          code_hash?: string
          consumed_at?: string | null
          expires_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "child_pairing_codes_child_id_fkey"
            columns: ["child_id"]
            isOneToOne: true
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      completed_activity_passes: {
        Row: {
          earned_minutes: number
          ended_at: string
          gps_meters: number | null
          id: string
          profile_id: string
          started_at: string
          steps: number
          verified_meters: number
          verified_steps: number
        }
        ComputedFields: never
        Insert: {
          earned_minutes: number
          ended_at: string
          gps_meters?: number | null
          id: string
          profile_id: string
          started_at: string
          steps: number
          verified_meters?: number
          verified_steps?: number
        }
        Update: {
          earned_minutes?: number
          ended_at?: string
          gps_meters?: number | null
          id?: string
          profile_id?: string
          started_at?: string
          steps?: number
          verified_meters?: number
          verified_steps?: number
        }
        Relationships: [
          {
            foreignKeyName: "completed_activity_passes_profile_id_fkey"
            columns: ["profile_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      current_daily_steps: {
        Row: {
          child_id: string
          day: string
          steps: number
        }
        ComputedFields: never
        Insert: {
          child_id: string
          day: string
          steps: number
        }
        Update: {
          child_id?: string
          day?: string
          steps?: number
        }
        Relationships: [
          {
            foreignKeyName: "current_daily_steps_child_id_fkey"
            columns: ["child_id"]
            isOneToOne: true
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      daily_screen_time_credits: {
        Row: {
          child_id: string
          day: string
          expired_minutes: number
          granted_at: string
          minutes: number
        }
        ComputedFields: never
        Insert: {
          child_id: string
          day: string
          expired_minutes?: number
          granted_at?: string
          minutes: number
        }
        Update: {
          child_id?: string
          day?: string
          expired_minutes?: number
          granted_at?: string
          minutes?: number
        }
        Relationships: [
          {
            foreignKeyName: "daily_screen_time_credits_child_id_fkey"
            columns: ["child_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      daily_screen_time_settings: {
        Row: {
          birth_year: number | null
          boosted_subjects: string[]
          child_id: string
          daily_steps_max_minutes: number | null
          max_daily_minutes: number | null
          minutes: number
          minutes_per_km: number | null
          steps_per_minute: number | null
          task_level: number | null
          updated_at: string
          updated_by: string | null
        }
        ComputedFields: never
        Insert: {
          birth_year?: number | null
          boosted_subjects?: string[]
          child_id: string
          daily_steps_max_minutes?: number | null
          max_daily_minutes?: number | null
          minutes?: number
          minutes_per_km?: number | null
          steps_per_minute?: number | null
          task_level?: number | null
          updated_at?: string
          updated_by?: string | null
        }
        Update: {
          birth_year?: number | null
          boosted_subjects?: string[]
          child_id?: string
          daily_steps_max_minutes?: number | null
          max_daily_minutes?: number | null
          minutes?: number
          minutes_per_km?: number | null
          steps_per_minute?: number | null
          task_level?: number | null
          updated_at?: string
          updated_by?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "daily_screen_time_settings_child_id_fkey"
            columns: ["child_id"]
            isOneToOne: true
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "daily_screen_time_settings_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      device_change_attempts: {
        Row: {
          blocked_until: string | null
          child_id: string
          failed_attempts: number
        }
        ComputedFields: never
        Insert: {
          blocked_until?: string | null
          child_id: string
          failed_attempts?: number
        }
        Update: {
          blocked_until?: string | null
          child_id?: string
          failed_attempts?: number
        }
        Relationships: [
          {
            foreignKeyName: "device_change_attempts_child_id_fkey"
            columns: ["child_id"]
            isOneToOne: true
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      device_change_codes: {
        Row: {
          child_id: string
          code_hash: string
          consumed_at: string | null
          created_by: string
          expires_at: string
        }
        ComputedFields: never
        Insert: {
          child_id: string
          code_hash: string
          consumed_at?: string | null
          created_by: string
          expires_at: string
        }
        Update: {
          child_id?: string
          code_hash?: string
          consumed_at?: string | null
          created_by?: string
          expires_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "device_change_codes_child_id_fkey"
            columns: ["child_id"]
            isOneToOne: true
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "device_change_codes_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      downtime_schedules: {
        Row: {
          child_id: string
          created_at: string
          days_enabled: string[]
          end_time: string
          id: string
          is_enabled: boolean
          parent_id: string
          start_time: string
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          child_id: string
          created_at?: string
          days_enabled?: string[]
          end_time?: string
          id?: string
          is_enabled?: boolean
          parent_id: string
          start_time?: string
          updated_at?: string
        }
        Update: {
          child_id?: string
          created_at?: string
          days_enabled?: string[]
          end_time?: string
          id?: string
          is_enabled?: boolean
          parent_id?: string
          start_time?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "downtime_schedules_child_id_fkey"
            columns: ["child_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "downtime_schedules_parent_id_fkey"
            columns: ["parent_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      memory_rounds: {
        Row: {
          day: string
          earned_minutes: number
          exercise: string
          id: string
          play_number: number | null
          profile_id: string
          sequences: number
          started_at: string
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          day: string
          earned_minutes?: number
          exercise: string
          id: string
          play_number?: number | null
          profile_id: string
          sequences?: number
          started_at: string
          updated_at?: string
        }
        Update: {
          day?: string
          earned_minutes?: number
          exercise?: string
          id?: string
          play_number?: number | null
          profile_id?: string
          sequences?: number
          started_at?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "memory_rounds_profile_id_fkey"
            columns: ["profile_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      movement_challenge_rewards: {
        Row: {
          challenge_id: string
          child_id: string
          claimed_at: string | null
          minutes: number
          pass_id: string | null
          period_start: string
          rewarded_at: string
        }
        ComputedFields: never
        Insert: {
          challenge_id: string
          child_id: string
          claimed_at?: string | null
          minutes: number
          pass_id?: string | null
          period_start: string
          rewarded_at?: string
        }
        Update: {
          challenge_id?: string
          child_id?: string
          claimed_at?: string | null
          minutes?: number
          pass_id?: string | null
          period_start?: string
          rewarded_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "movement_challenge_rewards_challenge_id_fkey"
            columns: ["challenge_id"]
            isOneToOne: false
            referencedRelation: "movement_challenges"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "movement_challenge_rewards_child_id_fkey"
            columns: ["child_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      movement_challenges: {
        Row: {
          active: boolean
          description: string
          id: string
          kind: string
          min_meters: number
          period: string
          reward_minutes: number
          sort: number
          target: number
          title: string
        }
        ComputedFields: never
        Insert: {
          active?: boolean
          description?: string
          id: string
          kind: string
          min_meters?: number
          period: string
          reward_minutes: number
          sort?: number
          target: number
          title: string
        }
        Update: {
          active?: boolean
          description?: string
          id?: string
          kind?: string
          min_meters?: number
          period?: string
          reward_minutes?: number
          sort?: number
          target?: number
          title?: string
        }
        Relationships: []
      }
      movement_day_credits: {
        Row: {
          credited_minutes: number
          daily_steps: number
          day: string
          pass_gps_meters: number
          pass_minutes: number
          pass_steps: number
          profile_id: string
          verified_pass_steps: number
        }
        ComputedFields: never
        Insert: {
          credited_minutes?: number
          daily_steps?: number
          day: string
          pass_gps_meters?: number
          pass_minutes?: number
          pass_steps?: number
          profile_id: string
          verified_pass_steps?: number
        }
        Update: {
          credited_minutes?: number
          daily_steps?: number
          day?: string
          pass_gps_meters?: number
          pass_minutes?: number
          pass_steps?: number
          profile_id?: string
          verified_pass_steps?: number
        }
        Relationships: [
          {
            foreignKeyName: "movement_day_credits_profile_id_fkey"
            columns: ["profile_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      parent_child_links: {
        Row: {
          child_id: string
          created_at: string
          id: string
          parent_id: string
        }
        ComputedFields: never
        Insert: {
          child_id: string
          created_at?: string
          id?: string
          parent_id: string
        }
        Update: {
          child_id?: string
          created_at?: string
          id?: string
          parent_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "parent_child_links_child_id_fkey"
            columns: ["child_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "parent_child_links_parent_id_fkey"
            columns: ["parent_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      parent_pairing_attempts: {
        Row: {
          blocked_until: string | null
          failed_attempts: number
          parent_id: string
        }
        ComputedFields: never
        Insert: {
          blocked_until?: string | null
          failed_attempts?: number
          parent_id: string
        }
        Update: {
          blocked_until?: string | null
          failed_attempts?: number
          parent_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "parent_pairing_attempts_parent_id_fkey"
            columns: ["parent_id"]
            isOneToOne: true
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      profiles: {
        Row: {
          avatar_url: string | null
          created_at: string
          daily_step_goal: number | null
          display_name: string
          id: string
          onboarding_complete: boolean
          role: Database["public"]["Enums"]["user_role"]
          updated_at: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          avatar_url?: string | null
          created_at?: string
          daily_step_goal?: number | null
          display_name: string
          id?: string
          onboarding_complete?: boolean
          role: Database["public"]["Enums"]["user_role"]
          updated_at?: string
          user_id: string
        }
        Update: {
          avatar_url?: string | null
          created_at?: string
          daily_step_goal?: number | null
          display_name?: string
          id?: string
          onboarding_complete?: boolean
          role?: Database["public"]["Enums"]["user_role"]
          updated_at?: string
          user_id?: string
        }
        Relationships: []
      }
      screen_time_balance: {
        Row: {
          id: string
          last_updated: string
          minutes_remaining: number
          user_id: string
        }
        ComputedFields: never
        Insert: {
          id?: string
          last_updated?: string
          minutes_remaining?: number
          user_id: string
        }
        Update: {
          id?: string
          last_updated?: string
          minutes_remaining?: number
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "screen_time_balance_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: true
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      screen_time_grants: {
        Row: {
          child_id: string
          created_at: string
          id: string
          minutes: number
          parent_id: string
          request_id: string | null
        }
        ComputedFields: never
        Insert: {
          child_id: string
          created_at?: string
          id: string
          minutes: number
          parent_id: string
          request_id?: string | null
        }
        Update: {
          child_id?: string
          created_at?: string
          id?: string
          minutes?: number
          parent_id?: string
          request_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "screen_time_grants_child_id_fkey"
            columns: ["child_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "screen_time_grants_parent_id_fkey"
            columns: ["parent_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "screen_time_grants_request_id_fkey"
            columns: ["request_id"]
            isOneToOne: true
            referencedRelation: "screen_time_requests"
            referencedColumns: ["id"]
          },
        ]
      }
      screen_time_lots: {
        Row: {
          child_id: string
          earned_at: string
          expires_at: string
          id: number
          minutes: number
          remaining: number
          source: string
        }
        ComputedFields: never
        Insert: {
          child_id: string
          earned_at?: string
          expires_at?: string
          id?: never
          minutes: number
          remaining: number
          source: string
        }
        Update: {
          child_id?: string
          earned_at?: string
          expires_at?: string
          id?: never
          minutes?: number
          remaining?: number
          source?: string
        }
        Relationships: [
          {
            foreignKeyName: "screen_time_lots_child_id_fkey"
            columns: ["child_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      screen_time_requests: {
        Row: {
          child_id: string
          created_at: string
          id: string
          parent_id: string
          requested_minutes: number
          responded_at: string | null
          status: string
        }
        ComputedFields: never
        Insert: {
          child_id: string
          created_at?: string
          id?: string
          parent_id: string
          requested_minutes?: number
          responded_at?: string | null
          status?: string
        }
        Update: {
          child_id?: string
          created_at?: string
          id?: string
          parent_id?: string
          requested_minutes?: number
          responded_at?: string | null
          status?: string
        }
        Relationships: [
          {
            foreignKeyName: "screen_time_requests_child_id_fkey"
            columns: ["child_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "screen_time_requests_parent_id_fkey"
            columns: ["parent_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      screen_time_sessions: {
        Row: {
          balance_after: number
          consumed_lots: Json | null
          device_id: string
          ended_at: string | null
          expires_at: string
          id: string
          minutes: number
          profile_id: string
          refunded_minutes: number
          started_at: string
        }
        ComputedFields: never
        Insert: {
          balance_after: number
          consumed_lots?: Json | null
          device_id: string
          ended_at?: string | null
          expires_at: string
          id: string
          minutes: number
          profile_id: string
          refunded_minutes?: number
          started_at?: string
        }
        Update: {
          balance_after?: number
          consumed_lots?: Json | null
          device_id?: string
          ended_at?: string | null
          expires_at?: string
          id?: string
          minutes?: number
          profile_id?: string
          refunded_minutes?: number
          started_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "screen_time_sessions_profile_id_fkey"
            columns: ["profile_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
      task_rounds: {
        Row: {
          correct: number
          created_at: string
          day: string
          earned_minutes: number
          id: string
          level: number
          minutes_per_correct: number
          profile_id: string
          started_at: string
          subject: string
          total: number
        }
        ComputedFields: never
        Insert: {
          correct: number
          created_at?: string
          day: string
          earned_minutes: number
          id: string
          level: number
          minutes_per_correct?: number
          profile_id: string
          started_at: string
          subject: string
          total: number
        }
        Update: {
          correct?: number
          created_at?: string
          day?: string
          earned_minutes?: number
          id?: string
          level?: number
          minutes_per_correct?: number
          profile_id?: string
          started_at?: string
          subject?: string
          total?: number
        }
        Relationships: [
          {
            foreignKeyName: "task_rounds_profile_id_fkey"
            columns: ["profile_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
        ]
      }
    }
    Views: {
      [_ in never]: never
    }
    Functions: {
      bind_child_device: {
        Args: { p_device_id: string; p_platform: string }
        Returns: Json
      }
      child_downtime_bounds: {
        Args: { p_at: string; p_child_id: string }
        Returns: {
          active_until: string
          next_start: string
        }[]
      }
      claim_daily_screen_time: { Args: { p_child_id: string }; Returns: Json }
      claim_daily_steps: {
        Args: { p_day: string; p_steps: number }
        Returns: Json
      }
      claim_movement_challenge: {
        Args: { p_challenge_id: string; p_period_start: string }
        Returns: Json
      }
      complete_step_pass: {
        Args: {
          p_active_minutes: number
          p_day: string
          p_distance: number
          p_ended_at: string
          p_gps_meters?: number
          p_id: string
          p_started_at: string
          p_steps: number
        }
        Returns: Json
      }
      complete_task_round: {
        Args: {
          p_correct: number
          p_id: string
          p_level: number
          p_started_at: string
          p_subject: string
          p_total: number
        }
        Returns: Json
      }
      consume_child_pairing_code: { Args: { p_code: string }; Returns: Json }
      consume_device_change_code: { Args: { p_code: string }; Returns: Json }
      create_child_pairing_code: {
        Args: Record<PropertyKey, never>
        Returns: Json
      }
      create_device_change_code: { Args: { p_child_id: string }; Returns: Json }
      delete_account_data: { Args: { p_profile: string }; Returns: undefined }
      delete_child_account: { Args: { p_child_id: string }; Returns: Json }
      delete_my_account: { Args: { p_code?: string }; Returns: Json }
      end_screen_time_session: { Args: { p_id: string }; Returns: Json }
      expire_screen_time: { Args: { p_child: string }; Returns: number }
      grant_screen_time: {
        Args: {
          p_child_id: string
          p_id: string
          p_minutes: number
          p_request_id?: string
        }
        Returns: number
      }
      is_child_of_profile: { Args: { profile_id: string }; Returns: boolean }
      is_parent_of_profile: { Args: { profile_id: string }; Returns: boolean }
      memory_play_minutes: {
        Args: { p_play_number: number; p_record: number; p_sequences: number }
        Returns: number
      }
      memory_status: { Args: Record<PropertyKey, never>; Returns: Json }
      movement_challenge_claims: {
        Args: Record<PropertyKey, never>
        Returns: Json
      }
      movement_challenge_progress: {
        Args: { p_child: string; p_day: string }
        Returns: {
          challenge_id: string
          period_start: string
          progress: number
          progress_with_today: number
          rewarded: boolean
          today_meters: number
        }[]
      }
      movement_challenges_today: {
        Args: Record<PropertyKey, never>
        Returns: Json
      }
      movement_day_minutes: {
        Args: { p_day: string; p_profile: string }
        Returns: number
      }
      movement_formula: {
        Args: { p_child: string }
        Returns: Record<string, unknown>
      }
      movement_pass_minutes: {
        Args: {
          p_meters: number
          p_minutes_per_km: number
          p_steps: number
          p_steps_per_minute: number
        }
        Returns: number
      }
      movement_streak: {
        Args: {
          p_child: string
          p_end: string
          p_min: number
          p_start: string
          p_with: string
        }
        Returns: number
      }
      owns_profile: { Args: { profile_id: string }; Returns: boolean }
      redeem_screen_time: {
        Args: { p_device_id: string; p_id: string; p_minutes: number }
        Returns: Json
      }
      release_child_device: { Args: { p_child_id: string }; Returns: Json }
      reward_movement_challenges: {
        Args: { p_child: string; p_day: string; p_pass: string }
        Returns: Json
      }
      save_memory_round: {
        Args: {
          p_exercise: string
          p_id: string
          p_sequences: number
          p_started_at: string
        }
        Returns: Json
      }
      set_child_app_icons: { Args: { p_icons: Json }; Returns: number }
      set_daily_screen_time: {
        Args: { p_child_id: string; p_minutes: number }
        Returns: Json
      }
      set_daily_step_goal: {
        Args: { p_goal: number; p_import?: boolean; p_profile_id: string }
        Returns: number
      }
      set_max_daily_screen_time: {
        Args: { p_child_id: string; p_minutes: number }
        Returns: Json
      }
      set_movement_formula: {
        Args: {
          p_birth_year: number
          p_child_id: string
          p_daily_steps_max_minutes: number
          p_minutes_per_km: number
          p_steps_per_minute: number
        }
        Returns: Json
      }
      set_task_boosts: {
        Args: { p_child_id: string; p_subjects: string[] }
        Returns: Json
      }
      set_task_level: {
        Args: { p_child_id: string; p_level: number }
        Returns: Json
      }
      settle_daily_screen_time: { Args: { p_child: string }; Returns: Json }
      sync_child_apps: { Args: { p_apps: Json }; Returns: number }
    }
    Enums: {
      user_role: "parent" | "child"
    }
    CompositeTypes: {
      [_ in never]: never
    }
  }
}

type DatabaseWithoutInternals = Omit<Database, "__InternalSupabase">

type DefaultSchema = DatabaseWithoutInternals[Extract<keyof Database, "public">]

export type Tables<
  DefaultSchemaTableNameOrOptions extends
    | keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
        DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
      DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])[TableName] extends {
      Row: infer R
    }
    ? R
    : never
  : DefaultSchemaTableNameOrOptions extends keyof (DefaultSchema["Tables"] &
        DefaultSchema["Views"])
    ? (DefaultSchema["Tables"] &
        DefaultSchema["Views"])[DefaultSchemaTableNameOrOptions] extends {
        Row: infer R
      }
      ? R
      : never
    : never

export type TablesInsert<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Insert: infer I
    }
    ? I
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Insert: infer I
      }
      ? I
      : never
    : never

export type TablesUpdate<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Update: infer U
    }
    ? U
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Update: infer U
      }
      ? U
      : never
    : never

export type Enums<
  DefaultSchemaEnumNameOrOptions extends
    | keyof DefaultSchema["Enums"]
    | { schema: keyof DatabaseWithoutInternals },
  EnumName extends (DefaultSchemaEnumNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"]
    : never) = never,
> = DefaultSchemaEnumNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"][EnumName]
  : DefaultSchemaEnumNameOrOptions extends keyof DefaultSchema["Enums"]
    ? DefaultSchema["Enums"][DefaultSchemaEnumNameOrOptions]
    : never

export type CompositeTypes<
  PublicCompositeTypeNameOrOptions extends
    | keyof DefaultSchema["CompositeTypes"]
    | { schema: keyof DatabaseWithoutInternals },
  CompositeTypeName extends (PublicCompositeTypeNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"]
    : never) = never,
> = PublicCompositeTypeNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"][CompositeTypeName]
  : PublicCompositeTypeNameOrOptions extends keyof DefaultSchema["CompositeTypes"]
    ? DefaultSchema["CompositeTypes"][PublicCompositeTypeNameOrOptions]
    : never

export const Constants = {
  public: {
    Enums: {
      user_role: ["parent", "child"],
    },
  },
} as const
