import type { JsonValue } from '../../../protocol/src/canonical.ts';
import { CAPABILITY_EFFECTS, META_EFFECTS } from '../../../protocol/src/core.ts';
import type { EffectKind, PermissionEffect } from '../../../protocol/src/core.ts';
import { LIMITS, isShellWildcardAllowed, isWriteWildcardAllowed } from '../../../protocol/src/limits.ts';

const VALID_EFFECTS = new Set<string>([...CAPABILITY_EFFECTS, ...META_EFFECTS]);

/** Forbidden extension capabilities enforced by policy-layer boundary (§9). */
export const FORBIDDEN_EXTENSION_KEYS = [
  'replaceAgentLoop',
  'agentLoop',
  'customEffectKinds',
  'effectVocabulary',
  'eventLogWriter',
  'mutateEventLog',
  'disableGuards',
  'relaxAntiLoop',
  'approvalFailOpen',
  'disableSandbox',
  'relaxPathConfinement',
  'customProjection',
  'projectionOverride',
] as const;

export interface PromptSectionExtension {
  name: string;
  order: number;
  template: string;
  condition?: string;
}

export interface CompactionConfigExtension {
  thresholdRatio?: number;
  strategy?: 'model' | 'mechanical';
  prompt?: string;
}

export interface SkillPackExtension {
  name: string;
  description: string;
  markdown: string;
}

export interface PresetExtension {
  name: string;
  tools: string[];
  rules: Array<{ action: string; resource: string; effect: PermissionEffect }>;
  route?: string;
  maxSteps?: number;
}

export interface SubagentSpecExtension {
  name: string;
  description: string;
  preset?: string;
  prompt: string;
  fork?: boolean;
}

export interface ToolPluginExtension {
  name: string;
  description: string;
  parameters: JsonValue;
  requiredEffects: EffectKind[];
  permissionAction: string;
  sandboxProfile: 'workspace-read' | 'workspace-write' | 'shell-sandbox' | 'none';
}

export interface ExtensionRejection {
  id: string;
  reason: string;
  at: number;
}

export interface ExtensionManifest {
  id: string;
  version: string;
  promptSections?: PromptSectionExtension[];
  compaction?: CompactionConfigExtension;
  skills?: SkillPackExtension[];
  presets?: PresetExtension[];
  subagents?: SubagentSpecExtension[];
  tools?: ToolPluginExtension[];
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

/**
 * Policy-layer extension registry (§9). Only declarative prompt sections,
 * compaction configs, skills, presets, subagent specs, and declared host tool
 * plugins are permitted. Any attempt to replace AgentLoop, alter the effect
 * vocabulary, tamper with the log, weaken guards/anti-loop/approvals/sandbox,
 * or register a custom projection is rejected and recorded.
 */
export class ExtensionRegistry {
  readonly promptSections: PromptSectionExtension[] = [];
  readonly skills = new Map<string, SkillPackExtension>();
  readonly presets = new Map<string, PresetExtension>();
  readonly subagents = new Map<string, SubagentSpecExtension>();
  readonly tools = new Map<string, ToolPluginExtension>();
  readonly rejections: ExtensionRejection[] = [];
  compactionConfig: CompactionConfigExtension | undefined;

  private reject(id: string, reason: string): { ok: false; reason: string } {
    this.rejections.push({ id, reason, at: Date.now() });
    return { ok: false, reason };
  }

  register(raw: unknown): { ok: true; id: string } | { ok: false; reason: string } {
    if (!isRecord(raw)) return this.reject('<unknown>', 'extension manifest must be an object');
    const id = typeof raw['id'] === 'string' && raw['id'].length > 0 ? raw['id'] : '<unknown>';
    if (id === '<unknown>' || typeof raw['version'] !== 'string' || raw['version'].length === 0) {
      return this.reject(id, 'extension manifest requires non-empty id and version');
    }

    for (const forbidden of FORBIDDEN_EXTENSION_KEYS) {
      if (raw[forbidden] !== undefined) {
        return this.reject(id, `forbidden policy-layer override: ${forbidden}`);
      }
    }

    if (raw['tools'] !== undefined) {
      if (!Array.isArray(raw['tools'])) return this.reject(id, 'tools must be an array');
      for (const tool of raw['tools']) {
        if (!isRecord(tool)) return this.reject(id, 'tool plugin entry must be an object');
        for (const field of ['name', 'permissionAction', 'sandboxProfile']) {
          if (typeof tool[field] !== 'string' || (tool[field] as string).length === 0) {
            return this.reject(id, `tool plugin missing required field: ${field}`);
          }
        }
        if (!Array.isArray(tool['requiredEffects']) || tool['requiredEffects'].length === 0) {
          return this.reject(id, `tool plugin ${String(tool['name'])} must declare requiredEffects`);
        }
        for (const eff of tool['requiredEffects']) {
          if (typeof eff !== 'string' || !VALID_EFFECTS.has(eff)) {
            return this.reject(id, `unknown effect kind in tool plugin: ${String(eff)}`);
          }
        }
        if (!['workspace-read', 'workspace-write', 'shell-sandbox', 'none'].includes(tool['sandboxProfile'] as string)) {
          return this.reject(id, `invalid sandboxProfile: ${String(tool['sandboxProfile'])}`);
        }
      }
    }

    if (raw['compaction'] !== undefined) {
      if (!isRecord(raw['compaction'])) return this.reject(id, 'compaction config must be an object');
      const ratio = raw['compaction']['thresholdRatio'];
      if (ratio !== undefined && (typeof ratio !== 'number' || !Number.isFinite(ratio) || ratio <= 0 || ratio > 1)) {
        return this.reject(id, 'compaction.thresholdRatio must be within (0, 1]');
      }
    }

    if (raw['presets'] !== undefined) {
      if (!Array.isArray(raw['presets'])) return this.reject(id, 'presets must be an array');
      for (const preset of raw['presets']) {
        if (!isRecord(preset) || typeof preset['name'] !== 'string' || !Array.isArray(preset['tools']) || !Array.isArray(preset['rules'])) {
          return this.reject(id, 'invalid preset definition');
        }
        if (preset['maxSteps'] !== undefined) {
          const maxSteps = preset['maxSteps'];
          if (typeof maxSteps !== 'number' || !Number.isInteger(maxSteps) || maxSteps < 1 || maxSteps > LIMITS.hardStepLimit) {
            return this.reject(id, `preset maxSteps must be an integer in 1..${LIMITS.hardStepLimit}`);
          }
        }
        for (const rule of preset['rules']) {
          if (
            !isRecord(rule) ||
            typeof rule['action'] !== 'string' ||
            typeof rule['resource'] !== 'string' ||
            (rule['effect'] !== 'allow' && rule['effect'] !== 'ask' && rule['effect'] !== 'deny')
          ) {
            return this.reject(id, 'invalid rule in preset');
          }
          if (rule['action'] === 'shell' && rule['effect'] === 'allow' && !isShellWildcardAllowed(rule['resource'])) {
            return this.reject(id, 'preset cannot allow bare shell wildcard *');
          }
          if (
            (rule['action'] === 'write' || rule['action'] === 'edit' || rule['action'] === 'patch') &&
            rule['effect'] === 'allow' &&
            !isWriteWildcardAllowed(rule['resource'])
          ) {
            return this.reject(id, `preset cannot allow wildcard ${rule['resource']} for ${rule['action']}`);
          }
        }
      }
    }

    const manifest = raw as unknown as ExtensionManifest;
    if (manifest.promptSections !== undefined) {
      for (const section of manifest.promptSections) {
        this.promptSections.push({ ...section });
      }
      this.promptSections.sort((a, b) => a.order - b.order);
    }
    if (manifest.compaction !== undefined) {
      this.compactionConfig = { ...manifest.compaction };
    }
    if (manifest.skills !== undefined) {
      for (const skill of manifest.skills) {
        this.skills.set(skill.name, { ...skill });
      }
    }
    if (manifest.presets !== undefined) {
      for (const preset of manifest.presets) {
        this.presets.set(preset.name, { ...preset });
      }
    }
    if (manifest.subagents !== undefined) {
      for (const subagent of manifest.subagents) {
        this.subagents.set(subagent.name, { ...subagent });
      }
    }
    if (manifest.tools !== undefined) {
      for (const tool of manifest.tools) {
        this.tools.set(tool.name, { ...tool });
      }
    }
    return { ok: true, id };
  }

  /** Render prompt sections in order, optionally evaluating simple truthy flags. */
  renderPromptSections(context: Record<string, boolean> = {}): string[] {
    return this.promptSections
      .filter((section) => section.condition === undefined || context[section.condition] === true)
      .map((section) => section.template);
  }

  /** Built-in `skill` tool lookup (§9). */
  getSkill(name: string): SkillPackExtension | undefined {
    return this.skills.get(name);
  }

  summary(): {
    promptSections: number;
    skills: string[];
    presets: string[];
    subagents: string[];
    tools: string[];
    rejections: ExtensionRejection[];
  } {
    return {
      promptSections: this.promptSections.length,
      skills: [...this.skills.keys()].sort(),
      presets: [...this.presets.keys()].sort(),
      subagents: [...this.subagents.keys()].sort(),
      tools: [...this.tools.keys()].sort(),
      rejections: [...this.rejections],
    };
  }
}
