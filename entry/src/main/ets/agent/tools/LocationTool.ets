/*
 * Native HarmonyOS Location & Geocoder Tool (`location`).
 * Reuses existing module.json5 location permissions (LOCATION / APPROXIMATELY_LOCATION)
 * and operates strictly via one-shot APIs (never touching BackgroundKeepAliveManager's
 * continuous locationChange heartbeat):
 * - status: check location switch, geocoder availability, and permission grant status
 * - current: one-shot getCurrentLocation with optional automatic reverse geocoding
 * - last: instant getLastLocation with optional automatic reverse geocoding
 * - reverse_geocode: latitude/longitude -> formatted Chinese/local addresses
 * - geocode: address/place name -> coordinates
 *
 * SPDX-License-Identifier: Apache-2.0
 */
import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { geoLocationManager } from '@kit.LocationKit';
import hilog from '@ohos.hilog';
import { ToolDefinition, ToolFunctionDefinition, ToolParameters, ToolProperty, ToolResult } from '../types';
import { formatLocalIso } from './CalendarTool';

const DOMAIN: number = 0x3F00;
const TAG: string = 'LocationTool';

const LOCATION_PERMISSIONS: Permissions[] = [
  'ohos.permission.APPROXIMATELY_LOCATION',
  'ohos.permission.LOCATION'
];

export interface LocationPermissionSnapshot {
  granted: boolean;
  approximateGranted: boolean;
  preciseGranted: boolean;
  backgroundGranted: boolean;
  errorMessage?: string;
}

export interface LocationServiceProvider {
  checkPermissions(): LocationPermissionSnapshot;
  ensurePermissions(): Promise<LocationPermissionSnapshot>;
  isLocationEnabled(): boolean;
  isGeocoderAvailable(): boolean;
  getCurrentLocation(request: geoLocationManager.SingleLocationRequest): Promise<geoLocationManager.Location>;
  getLastLocation(): geoLocationManager.Location;
  getAddressesFromLocation(request: geoLocationManager.ReverseGeoCodeRequest): Promise<Array<geoLocationManager.GeoAddress>>;
  getAddressesFromLocationName(request: geoLocationManager.GeoCodeRequest): Promise<Array<geoLocationManager.GeoAddress>>;
}

export interface SerializedAddress {
  formatted: string;
  latitude?: number;
  longitude?: number;
  countryCode?: string;
  countryName?: string;
  administrativeArea?: string;
  subAdministrativeArea?: string;
  locality?: string;
  subLocality?: string;
  roadName?: string;
  subRoadName?: string;
  premises?: string;
  placeName?: string;
  postalCode?: string;
}

interface SerializedLocation {
  latitude: number;
  longitude: number;
  altitude: number;
  accuracy: number;
  speed: number;
  direction: number;
  timeStamp: number;
  timeIso: string;
}

interface LocationStatusPayload {
  ok: boolean;
  action: string;
  locationEnabled: boolean;
  geocoderAvailable: boolean;
  permissions: LocationPermissionSnapshot;
}

interface LocationFixPayload {
  ok: boolean;
  action: string;
  location: SerializedLocation;
  address?: SerializedAddress;
  geocodeWarning?: string;
}

interface GeocodePayload {
  ok: boolean;
  action: string;
  count: number;
  addresses: SerializedAddress[];
}

export function formatGeoAddress(addr: geoLocationManager.GeoAddress): SerializedAddress {
  const parts: string[] = [];
  if (addr.countryName && addr.countryName.length > 0) {
    parts.push(addr.countryName);
  }
  if (addr.administrativeArea && addr.administrativeArea.length > 0) {
    parts.push(addr.administrativeArea);
  }
  if (addr.locality && addr.locality.length > 0 && addr.locality !== addr.administrativeArea) {
    parts.push(addr.locality);
  }
  if (addr.subLocality && addr.subLocality.length > 0) {
    parts.push(addr.subLocality);
  }
  if (addr.roadName && addr.roadName.length > 0) {
    parts.push(addr.roadName);
  }
  if (addr.subRoadName && addr.subRoadName.length > 0) {
    parts.push(addr.subRoadName);
  }
  if (addr.premises && addr.premises.length > 0) {
    parts.push(addr.premises);
  }
  let formatted = '';
  if (addr.placeName && addr.placeName.length > 0) {
    formatted = addr.placeName;
  } else if (Array.isArray(addr.descriptions) && addr.descriptions.length > 0 && addr.descriptions[0].length > 0) {
    formatted = addr.descriptions[0];
  } else {
    formatted = parts.join('');
  }

  const out: SerializedAddress = {
    formatted: formatted
  };
  if (typeof addr.latitude === 'number' && Number.isFinite(addr.latitude)) {
    out.latitude = addr.latitude;
  }
  if (typeof addr.longitude === 'number' && Number.isFinite(addr.longitude)) {
    out.longitude = addr.longitude;
  }
  if (addr.countryCode) out.countryCode = addr.countryCode;
  if (addr.countryName) out.countryName = addr.countryName;
  if (addr.administrativeArea) out.administrativeArea = addr.administrativeArea;
  if (addr.subAdministrativeArea) out.subAdministrativeArea = addr.subAdministrativeArea;
  if (addr.locality) out.locality = addr.locality;
  if (addr.subLocality) out.subLocality = addr.subLocality;
  if (addr.roadName) out.roadName = addr.roadName;
  if (addr.subRoadName) out.subRoadName = addr.subRoadName;
  if (addr.premises) out.premises = addr.premises;
  if (addr.placeName) out.placeName = addr.placeName;
  if (addr.postalCode) out.postalCode = addr.postalCode;
  return out;
}

function serializeLocation(loc: geoLocationManager.Location): SerializedLocation {
  const ts = typeof loc.timeStamp === 'number' && loc.timeStamp > 0 ? loc.timeStamp : Date.now();
  return {
    latitude: loc.latitude,
    longitude: loc.longitude,
    altitude: loc.altitude,
    accuracy: loc.accuracy,
    speed: loc.speed,
    direction: loc.direction,
    timeStamp: ts,
    timeIso: formatLocalIso(ts)
  };
}

class DefaultLocationProvider implements LocationServiceProvider {
  private permissionPromise: Promise<LocationPermissionSnapshot> | null = null;

  private getAbilityContext(): common.UIAbilityContext | null {
    const ctx = AppStorage.get<common.UIAbilityContext>('abilityContext');
    return ctx ?? null;
  }

  private hasPermission(atManager: abilityAccessCtrl.AtManager, tokenId: number, perm: Permissions): boolean {
    try {
      return atManager.checkAccessTokenSync(tokenId, perm) === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
    } catch (_e) {
      return false;
    }
  }

  checkPermissions(): LocationPermissionSnapshot {
    const ctx = this.getAbilityContext();
    const tokenId = ctx?.applicationInfo?.accessTokenId ?? 0;
    if (!ctx || tokenId <= 0) {
      return {
        granted: false,
        approximateGranted: false,
        preciseGranted: false,
        backgroundGranted: false,
        errorMessage: 'UIAbilityContext is unavailable; open Swai foreground window first.'
      };
    }
    const atManager = abilityAccessCtrl.createAtManager();
    const approx = this.hasPermission(atManager, tokenId, 'ohos.permission.APPROXIMATELY_LOCATION');
    const precise = this.hasPermission(atManager, tokenId, 'ohos.permission.LOCATION');
    const bg = this.hasPermission(atManager, tokenId, 'ohos.permission.LOCATION_IN_BACKGROUND');
    return {
      granted: approx || precise,
      approximateGranted: approx,
      preciseGranted: precise,
      backgroundGranted: bg
    };
  }

  async ensurePermissions(): Promise<LocationPermissionSnapshot> {
    const current = this.checkPermissions();
    if (current.granted) {
      return current;
    }
    const ctx = this.getAbilityContext();
    if (!ctx) {
      return current;
    }
    if (this.permissionPromise !== null) {
      return await this.permissionPromise;
    }
    this.permissionPromise = (async (): Promise<LocationPermissionSnapshot> => {
      try {
        const atManager = abilityAccessCtrl.createAtManager();
        await atManager.requestPermissionsFromUser(ctx, LOCATION_PERMISSIONS);
        const after = this.checkPermissions();
        if (!after.granted) {
          after.errorMessage = 'Location permission denied (201). Please allow Location access for Swai in System Settings > Apps > Swai > Permissions.';
        }
        return after;
      } catch (err) {
        const bErr = err as BusinessError;
        return {
          granted: false,
          approximateGranted: false,
          preciseGranted: false,
          backgroundGranted: false,
          errorMessage: `Failed to request location permission (code ${bErr?.code ?? -1}): ${bErr?.message ?? err}`
        };
      } finally {
        this.permissionPromise = null;
      }
    })();
    return await this.permissionPromise;
  }

  isLocationEnabled(): boolean {
    return geoLocationManager.isLocationEnabled();
  }

  isGeocoderAvailable(): boolean {
    try {
      return geoLocationManager.isGeocoderAvailable();
    } catch (_e) {
      return false;
    }
  }

  async getCurrentLocation(request: geoLocationManager.SingleLocationRequest): Promise<geoLocationManager.Location> {
    return await geoLocationManager.getCurrentLocation(request);
  }

  getLastLocation(): geoLocationManager.Location {
    return geoLocationManager.getLastLocation();
  }

  async getAddressesFromLocation(request: geoLocationManager.ReverseGeoCodeRequest): Promise<Array<geoLocationManager.GeoAddress>> {
    return await geoLocationManager.getAddressesFromLocation(request);
  }

  async getAddressesFromLocationName(request: geoLocationManager.GeoCodeRequest): Promise<Array<geoLocationManager.GeoAddress>> {
    return await geoLocationManager.getAddressesFromLocationName(request);
  }
}

export class LocationTool {
  private static readonly defaultProvider: DefaultLocationProvider = new DefaultLocationProvider();
  private static customProvider: LocationServiceProvider | null = null;

  static setCustomProvider(provider: LocationServiceProvider | null): void {
    LocationTool.customProvider = provider;
  }

  private static getProvider(): LocationServiceProvider {
    return LocationTool.customProvider ?? LocationTool.defaultProvider;
  }

  static getDefinition(): ToolDefinition {
    const props: Record<string, ToolProperty> = {
      'action': new ToolProperty(
        'string',
        'Location operation: "status", "current", "last", "reverse_geocode", or "geocode".'
      ),
      'priority': new ToolProperty(
        'string',
        'For action="current": "fast" (default, PRIORITY_LOCATING_SPEED) or "accuracy" (PRIORITY_ACCURACY).'
      ),
      'timeout_ms': new ToolProperty('number', 'For action="current": locating timeout in ms (3000-30000, default 10000).'),
      'include_address': new ToolProperty('boolean', 'For action="current"/"last": also reverse-geocode coordinates into address (default true).'),
      'latitude': new ToolProperty('number', 'Latitude in [-90, 90] for action="reverse_geocode".'),
      'longitude': new ToolProperty('number', 'Longitude in [-180, 180] for action="reverse_geocode".'),
      'address': new ToolProperty('string', 'Address or place name to geocode for action="geocode".'),
      'locale': new ToolProperty('string', 'Optional locale string (e.g. "zh_CN", "en_US").'),
      'country': new ToolProperty('string', 'Optional country code filter (e.g. "CN") for action="geocode".'),
      'max_items': new ToolProperty('number', 'Max geocode results to return (1-10, default 3).')
    };
    const params = new ToolParameters(props, ['action']);
    const func = new ToolFunctionDefinition(
      'location',
      'Query HarmonyOS device location (current/last), reverse geocode coordinates to readable addresses, and geocode place names to coordinates via @kit.LocationKit.',
      params
    );
    return new ToolDefinition(func);
  }

  private static fail(toolCallId: string, message: string): ToolResult {
    return {
      toolCallId: toolCallId,
      toolName: 'location',
      output: '',
      error: message,
      isError: true
    };
  }

  private static ok(toolCallId: string, output: string): ToolResult {
    return {
      toolCallId: toolCallId,
      toolName: 'location',
      output: output,
      isError: false
    };
  }

  private static normalizeAction(raw: Object | undefined): string {
    if (typeof raw !== 'string') {
      return '';
    }
    const lower = raw.trim().toLowerCase();
    if (lower === 'get_location' || lower === 'locate' || lower === 'get_current') {
      return 'current';
    }
    if (lower === 'get_last' || lower === 'get_last_location' || lower === 'cached') {
      return 'last';
    }
    if (lower === 'reverse' || lower === 'to_address') {
      return 'reverse_geocode';
    }
    if (lower === 'search' || lower === 'to_coords') {
      return 'geocode';
    }
    return lower;
  }

  private static formatLocationError(action: string, err: Object): string {
    const bErr = err as BusinessError;
    const code = typeof bErr?.code === 'number' ? bErr.code : -1;
    const msg = typeof bErr?.message === 'string' && bErr.message.length > 0 ? bErr.message : `${err}`;

    if (code === 201) {
      return `Location permission denied (201): ${msg}. Please grant Location permission to Swai in System Settings.`;
    }
    if (code === 3301000) {
      return `Location service unavailable (3301000): ${msg}.`;
    }
    if (code === 3301100) {
      return `System location switch is OFF (3301100): please enable Location in HarmonyOS Control Center or Settings and retry.`;
    }
    if (code === 3301200) {
      return `Failed to obtain location fix (3301200): ${msg}. Signal may be weak indoors; try action="last" for cached location or move closer to a window.`;
    }
    if (code === 3301300 || code === 3301400) {
      return `Geocoder lookup failed (${code}): ${msg}. Ensure network connectivity is available.`;
    }
    return code > 0 ? `location.${action} failed (code ${code}): ${msg}` : `location.${action} failed: ${msg}`;
  }

  private static async tryAttachAddress(
    provider: LocationServiceProvider,
    loc: geoLocationManager.Location,
    locale: string,
    payload: LocationFixPayload
  ): Promise<void> {
    if (!provider.isGeocoderAvailable()) {
      payload.geocodeWarning = 'Geocoder service unavailable on this device.';
      return;
    }
    try {
      const req: geoLocationManager.ReverseGeoCodeRequest = {
        latitude: loc.latitude,
        longitude: loc.longitude,
        maxItems: 1,
        locale: locale
      };
      const addrs = await provider.getAddressesFromLocation(req);
      if (Array.isArray(addrs) && addrs.length > 0) {
        payload.address = formatGeoAddress(addrs[0]);
      }
    } catch (geoErr) {
      const bErr = geoErr as BusinessError;
      payload.geocodeWarning = `Reverse geocode skipped (${bErr?.code ?? -1}): ${bErr?.message ?? geoErr}`;
    }
  }

  static async execute(toolCallId: string, args: Record<string, Object>): Promise<ToolResult> {
    const action = LocationTool.normalizeAction(args['action']);
    if (action.length === 0) {
      return LocationTool.fail(
        toolCallId,
        'Missing required parameter "action" (expected: status, current, last, reverse_geocode, geocode).'
      );
    }

    const provider = LocationTool.getProvider();
    try {
      if (action === 'status') {
        const payload: LocationStatusPayload = {
          ok: true,
          action: 'status',
          locationEnabled: provider.isLocationEnabled(),
          geocoderAvailable: provider.isGeocoderAvailable(),
          permissions: provider.checkPermissions()
        };
        return LocationTool.ok(toolCallId, JSON.stringify(payload, null, 2));
      }

      if (action === 'current' || action === 'last') {
        if (!provider.isLocationEnabled()) {
          return LocationTool.fail(
            toolCallId,
            'System location switch is OFF (3301100): please enable Location in HarmonyOS Control Center or Settings and retry.'
          );
        }
        const permRes = await provider.ensurePermissions();
        if (!permRes.granted) {
          return LocationTool.fail(
            toolCallId,
            permRes.errorMessage ?? 'Location permission denied (201).'
          );
        }

        const includeAddress = args['include_address'] !== false;
        const locale = typeof args['locale'] === 'string' && (args['locale'] as string).trim().length > 0
          ? (args['locale'] as string).trim()
          : 'zh_CN';

        let loc: geoLocationManager.Location;
        if (action === 'current') {
          const priorityRaw = typeof args['priority'] === 'string' ? (args['priority'] as string).trim().toLowerCase() : 'fast';
          const priority = priorityRaw === 'accuracy'
            ? geoLocationManager.LocatingPriority.PRIORITY_ACCURACY
            : geoLocationManager.LocatingPriority.PRIORITY_LOCATING_SPEED;
          const rawTimeout = Number(args['timeout_ms'] ?? 10000);
          const timeoutMs = Number.isFinite(rawTimeout)
            ? Math.min(30000, Math.max(3000, Math.round(rawTimeout)))
            : 10000;
          const req: geoLocationManager.SingleLocationRequest = {
            locatingPriority: priority,
            locatingTimeoutMs: timeoutMs
          };
          loc = await provider.getCurrentLocation(req);
        } else {
          loc = provider.getLastLocation();
        }

        const payload: LocationFixPayload = {
          ok: true,
          action: action,
          location: serializeLocation(loc)
        };
        if (includeAddress) {
          await LocationTool.tryAttachAddress(provider, loc, locale, payload);
        }
        hilog.info(DOMAIN, TAG, 'location.%{public}s succeeded (accuracy=%{public}f)', action, loc.accuracy);
        return LocationTool.ok(toolCallId, JSON.stringify(payload, null, 2));
      }

      if (action === 'reverse_geocode') {
        if (!provider.isGeocoderAvailable()) {
          return LocationTool.fail(toolCallId, 'Geocoder service is unavailable on this device.');
        }
        const lat = Number(args['latitude'] ?? args['lat']);
        const lng = Number(args['longitude'] ?? args['lng'] ?? args['lon']);
        if (!Number.isFinite(lat) || lat < -90 || lat > 90 || !Number.isFinite(lng) || lng < -180 || lng > 180) {
          return LocationTool.fail(
            toolCallId,
            'Valid numeric "latitude" ([-90, 90]) and "longitude" ([-180, 180]) are required for action="reverse_geocode".'
          );
        }
        const rawMax = Number(args['max_items'] ?? 3);
        const maxItems = Number.isFinite(rawMax) ? Math.min(10, Math.max(1, Math.round(rawMax))) : 3;
        const locale = typeof args['locale'] === 'string' && (args['locale'] as string).trim().length > 0
          ? (args['locale'] as string).trim()
          : 'zh_CN';
        const req: geoLocationManager.ReverseGeoCodeRequest = {
          latitude: lat,
          longitude: lng,
          maxItems: maxItems,
          locale: locale
        };
        const rawAddrs = await provider.getAddressesFromLocation(req);
        const formatted: SerializedAddress[] = [];
        for (let i = 0; i < rawAddrs.length; i++) {
          formatted.push(formatGeoAddress(rawAddrs[i]));
        }
        const payload: GeocodePayload = {
          ok: true,
          action: 'reverse_geocode',
          count: formatted.length,
          addresses: formatted
        };
        return LocationTool.ok(toolCallId, JSON.stringify(payload, null, 2));
      }

      if (action === 'geocode') {
        if (!provider.isGeocoderAvailable()) {
          return LocationTool.fail(toolCallId, 'Geocoder service is unavailable on this device.');
        }
        const desc = typeof args['address'] === 'string'
          ? (args['address'] as string).trim()
          : (typeof args['query'] === 'string' ? (args['query'] as string).trim() : '');
        if (desc.length === 0) {
          return LocationTool.fail(toolCallId, 'Missing required non-empty parameter "address" for action="geocode".');
        }
        const rawMax = Number(args['max_items'] ?? 3);
        const maxItems = Number.isFinite(rawMax) ? Math.min(10, Math.max(1, Math.round(rawMax))) : 3;
        const locale = typeof args['locale'] === 'string' && (args['locale'] as string).trim().length > 0
          ? (args['locale'] as string).trim()
          : 'zh_CN';
        const req: geoLocationManager.GeoCodeRequest = {
          description: desc,
          maxItems: maxItems,
          locale: locale
        };
        if (typeof args['country'] === 'string' && (args['country'] as string).trim().length > 0) {
          req.country = (args['country'] as string).trim();
        }
        const rawAddrs = await provider.getAddressesFromLocationName(req);
        const formatted: SerializedAddress[] = [];
        for (let i = 0; i < rawAddrs.length; i++) {
          formatted.push(formatGeoAddress(rawAddrs[i]));
        }
        const payload: GeocodePayload = {
          ok: true,
          action: 'geocode',
          count: formatted.length,
          addresses: formatted
        };
        return LocationTool.ok(toolCallId, JSON.stringify(payload, null, 2));
      }

      return LocationTool.fail(
        toolCallId,
        `Unknown location action "${action}". Supported actions: status, current, last, reverse_geocode, geocode.`
      );
    } catch (err) {
      return LocationTool.fail(toolCallId, LocationTool.formatLocationError(action, err as Object));
    }
  }
}
