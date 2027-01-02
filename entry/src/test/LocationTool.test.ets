/*
 * Unit tests for LocationTool (`location` native service via @kit.LocationKit).
 *
 * SPDX-License-Identifier: Apache-2.0
 */
import { describe, it, expect } from '@ohos/hypium';
import { geoLocationManager } from '@kit.LocationKit';
import {
  formatGeoAddress,
  LocationPermissionSnapshot,
  LocationServiceProvider,
  LocationTool
} from '../main/ets/agent/tools/LocationTool';
import { ToolRegistry } from '../main/ets/agent/tools/ToolRegistry';

class MockLocationError extends Error {
  code: number;

  constructor(code: number, message: string) {
    super(message);
    this.code = code;
  }
}

class MockLocationProvider implements LocationServiceProvider {
  public enabled: boolean = true;
  public geocoderAvailable: boolean = true;
  public permSnapshot: LocationPermissionSnapshot = {
    granted: true,
    approximateGranted: true,
    preciseGranted: true,
    backgroundGranted: false
  };
  public lastPriority: number = 0;
  public nextError: MockLocationError | null = null;

  checkPermissions(): LocationPermissionSnapshot {
    return this.permSnapshot;
  }

  async ensurePermissions(): Promise<LocationPermissionSnapshot> {
    return this.permSnapshot;
  }

  isLocationEnabled(): boolean {
    return this.enabled;
  }

  isGeocoderAvailable(): boolean {
    return this.geocoderAvailable;
  }

  async getCurrentLocation(request: geoLocationManager.SingleLocationRequest): Promise<geoLocationManager.Location> {
    this.lastPriority = request.locatingPriority;
    if (this.nextError !== null) {
      const err = this.nextError;
      this.nextError = null;
      throw err;
    }
    return {
      latitude: 39.9087,
      longitude: 116.3975,
      altitude: 43,
      accuracy: 12,
      speed: 0,
      timeStamp: 1797231600000,
      direction: 0,
      timeSinceBoot: 1000
    };
  }

  getLastLocation(): geoLocationManager.Location {
    return {
      latitude: 31.2304,
      longitude: 121.4737,
      altitude: 10,
      accuracy: 25,
      speed: 0,
      timeStamp: 1797231500000,
      direction: 0,
      timeSinceBoot: 900
    };
  }

  async getAddressesFromLocation(request: geoLocationManager.ReverseGeoCodeRequest): Promise<Array<geoLocationManager.GeoAddress>> {
    return [
      {
        latitude: request.latitude,
        longitude: request.longitude,
        countryName: '中国',
        administrativeArea: '北京市',
        locality: '北京市',
        subLocality: '东城区',
        roadName: '东长安街',
        placeName: '北京市东城区东长安街天安门'
      }
    ];
  }

  async getAddressesFromLocationName(request: geoLocationManager.GeoCodeRequest): Promise<Array<geoLocationManager.GeoAddress>> {
    return [
      {
        latitude: 39.9087,
        longitude: 116.3975,
        countryName: '中国',
        administrativeArea: '北京市',
        placeName: request.description
      }
    ];
  }
}

export default function locationToolTest() {
  describe('LocationToolTest', () => {
    it('formats_geo_address_cleanly', 0, () => {
      const addr = formatGeoAddress({
        countryName: '中国',
        administrativeArea: '广东省',
        locality: '深圳市',
        subLocality: '南山区',
        roadName: '深南大道'
      });
      expect(addr.formatted).assertEqual('中国广东省深圳市南山区深南大道');
    });

    it('supports_status_current_last_and_geocoding_via_registry', 0, async () => {
      const provider = new MockLocationProvider();
      LocationTool.setCustomProvider(provider);
      try {
        const statusRes = await LocationTool.execute('loc-1', { 'action': 'status' });
        expect(statusRes.isError).assertFalse();
        const statusObj = JSON.parse(statusRes.output) as Record<string, Object>;
        expect(statusObj['locationEnabled']).assertTrue();
        expect(statusObj['geocoderAvailable']).assertTrue();

        const currentRes = await ToolRegistry.executeRaw({
          id: 'loc-2',
          type: 'function',
          function: { name: 'location', arguments: JSON.stringify({ action: 'current', priority: 'accuracy' }) }
        });
        expect(currentRes.isError).assertFalse();
        expect(provider.lastPriority).assertEqual(geoLocationManager.LocatingPriority.PRIORITY_ACCURACY);
        const curObj = JSON.parse(currentRes.output) as Record<string, Object>;
        const loc = curObj['location'] as Record<string, Object>;
        const addr = curObj['address'] as Record<string, Object>;
        expect(loc['latitude']).assertEqual(39.9087);
        expect(addr['formatted']).assertEqual('北京市东城区东长安街天安门');

        const lastRes = await LocationTool.execute('loc-3', { 'action': 'last', 'include_address': false });
        expect(lastRes.isError).assertFalse();
        const lastObj = JSON.parse(lastRes.output) as Record<string, Object>;
        expect(lastObj['address']).assertUndefined();

        const revRes = await LocationTool.execute('loc-4', {
          'action': 'reverse_geocode',
          'latitude': 39.9087,
          'longitude': 116.3975
        });
        expect(revRes.isError).assertFalse();
        const revObj = JSON.parse(revRes.output) as Record<string, Object>;
        expect(revObj['count']).assertEqual(1);

        const geoRes = await LocationTool.execute('loc-5', {
          'action': 'geocode',
          'address': '天安门广场'
        });
        expect(geoRes.isError).assertFalse();
        const geoObj = JSON.parse(geoRes.output) as Record<string, Object>;
        expect(geoObj['count']).assertEqual(1);
      } finally {
        LocationTool.setCustomProvider(null);
      }
    });

    it('guards_disabled_switch_denied_permission_and_3301200_timeout', 0, async () => {
      const provider = new MockLocationProvider();
      LocationTool.setCustomProvider(provider);
      try {
        provider.enabled = false;
        const offRes = await LocationTool.execute('loc-e1', { 'action': 'current' });
        expect(offRes.isError).assertTrue();
        expect((offRes.error ?? '').includes('3301100')).assertTrue();

        provider.enabled = true;
        provider.permSnapshot = {
          granted: false,
          approximateGranted: false,
          preciseGranted: false,
          backgroundGranted: false,
          errorMessage: 'Location permission denied (201).'
        };
        const denyRes = await LocationTool.execute('loc-e2', { 'action': 'current' });
        expect(denyRes.isError).assertTrue();
        expect((denyRes.error ?? '').includes('201')).assertTrue();

        provider.permSnapshot = {
          granted: true,
          approximateGranted: true,
          preciseGranted: true,
          backgroundGranted: false
        };
        provider.nextError = new MockLocationError(3301200, 'Locating timeout');
        const timeoutRes = await LocationTool.execute('loc-e3', { 'action': 'current' });
        expect(timeoutRes.isError).assertTrue();
        expect((timeoutRes.error ?? '').includes('3301200')).assertTrue();
      } finally {
        LocationTool.setCustomProvider(null);
      }
    });
  });
}
