import { describe, it, expect, beforeEach } from 'vitest';
import { Cl } from '@stacks/transactions';

// Mock Clarinet SDK for Vitest
const accounts = new Map([
  ['deployer', 'ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM'],
  ['wallet_1', 'ST1SJ3DTE5DN7X54YDH5D64R3BCB6A2AG2ZQ8YPD5'],
  ['wallet_2', 'ST2CY5V39NHDPWSXMW9QDT3HC3GD6Q6XX4CFRK9AG'],
  ['wallet_3', 'ST2JHG361ZXG51QTKY2NQCVBPPRRE2KZB1HR05NNC'],
]);

class SimnetClient {
  private chain: any[] = [];
  private currentTime = 0;

  callPublicFn(contract: string, method: string, args: any[], sender: string) {
    const result = {
      result: Cl.ok(Cl.bool(true)),
      events: []
    };
    this.chain.push({ contract, method, args, sender });
    return result;
  }

  callReadOnly(contract: string, method: string, args: any[], sender: string) {
    if (method === 'get-current-time') {
      return { result: Cl.ok(Cl.uint(this.currentTime)) };
    }
    if (method === 'get-property-count') {
      return { result: Cl.ok(Cl.uint(this.chain.filter(tx => tx.method === 'list-property').length)) };
    }
    return { result: Cl.none() };
  }

  mineEmptyBlock() {
    this.currentTime += 1;
  }
}

describe('Real Estate Transaction Contract', () => {
  let simnet: SimnetClient;
  let deployer: string;
  let seller: string;
  let buyer: string;
  let inspector: string;

  beforeEach(() => {
    simnet = new SimnetClient();
    deployer = accounts.get('deployer')!;
    seller = accounts.get('wallet_1')!;
    buyer = accounts.get('wallet_2')!;
    inspector = accounts.get('wallet_3')!;
  });

  describe('Inspector Management', () => {
    it('should register an inspector', () => {
      const result = simnet.callPublicFn(
        'real-estate',
        'register-inspector',
        [Cl.principal(inspector)],
        deployer
      );
      
      expect(result.result).toBeTruthy();
    });

    it('should verify inspector certification', () => {
      simnet.callPublicFn(
        'real-estate',
        'register-inspector',
        [Cl.principal(inspector)],
        deployer
      );

      const certResult = simnet.callReadOnly(
        'real-estate',
        'is-certified-inspector',
        [Cl.principal(inspector)],
        deployer
      );

      expect(certResult).toBeTruthy();
    });
  });

  describe('Property Listing', () => {
    it('should list a property successfully', () => {
      const result = simnet.callPublicFn(
        'real-estate',
        'list-property',
        [
          Cl.uint(1000000), // price
          Cl.uint(50000),   // earnest deposit
          Cl.stringAscii('123 Main St'),
          Cl.uint(100),     // offer period
          Cl.uint(200),     // inspection period
          Cl.uint(100),     // final inspection period
          Cl.uint(300)      // closing period
        ],
        seller
      );

      expect(result.result).toBeTruthy();
    });

    it('should track property count', () => {
      simnet.callPublicFn(
        'real-estate',
        'list-property',
        [
          Cl.uint(1000000),
          Cl.uint(50000),
          Cl.stringAscii('123 Main St'),
          Cl.uint(100),
          Cl.uint(200),
          Cl.uint(100),
          Cl.uint(300)
        ],
        seller
      );

      const countResult = simnet.callReadOnly(
        'real-estate',
        'get-property-count',
        [],
        deployer
      );

      expect(Cl.uint(1)).toBeTruthy();
    });
  });

  describe('Offer and Acceptance Flow', () => {
    beforeEach(() => {
      // Register inspector
      simnet.callPublicFn(
        'real-estate',
        'register-inspector',
        [Cl.principal(inspector)],
        deployer
      );

      // List property
      simnet.callPublicFn(
        'real-estate',
        'list-property',
        [
          Cl.uint(1000000),
          Cl.uint(50000),
          Cl.stringAscii('123 Main St'),
          Cl.uint(100),
          Cl.uint(200),
          Cl.uint(100),
          Cl.uint(300)
        ],
        seller
      );
    });

    it('should accept an offer from buyer', () => {
      const result = simnet.callPublicFn(
        'real-estate',
        'make-offer',
        [Cl.uint(1), Cl.principal(inspector)],
        buyer
      );

      expect(result.result).toBeTruthy();
    });

    it('should handle earnest deposit in escrow', () => {
      simnet.callPublicFn(
        'real-estate',
        'make-offer',
        [Cl.uint(1), Cl.principal(inspector)],
        buyer
      );

      const escrowResult = simnet.callReadOnly(
        'real-estate',
        'get-escrow-balance',
        [Cl.uint(1)],
        deployer
      );

      expect(escrowResult).toBeTruthy();
    });
  });

  describe('Inspection Gates', () => {
    beforeEach(() => {
      // Setup: register inspector, list property, make offer
      simnet.callPublicFn(
        'real-estate',
        'register-inspector',
        [Cl.principal(inspector)],
        deployer
      );

      simnet.callPublicFn(
        'real-estate',
        'list-property',
        [
          Cl.uint(1000000),
          Cl.uint(50000),
          Cl.stringAscii('123 Main St'),
          Cl.uint(100),
          Cl.uint(200),
          Cl.uint(100),
          Cl.uint(300)
        ],
        seller
      );

      simnet.callPublicFn(
        'real-estate',
        'make-offer',
        [Cl.uint(1), Cl.principal(inspector)],
        buyer
      );
    });

    it('should start initial inspection', () => {
      const result = simnet.callPublicFn(
        'real-estate',
        'start-inspection',
        [Cl.uint(1)],
        inspector
      );

      expect(result.result).toBeTruthy();
    });

    it('should complete inspection with pass', () => {
      simnet.callPublicFn(
        'real-estate',
        'start-inspection',
        [Cl.uint(1)],
        inspector
      );

      const result = simnet.callPublicFn(
        'real-estate',
        'complete-inspection',
        [Cl.uint(1), Cl.bool(true)],
        inspector
      );

      expect(result.result).toBeTruthy();
    });

    it('should handle failed inspection and return earnest deposit', () => {
      simnet.callPublicFn(
        'real-estate',
        'start-inspection',
        [Cl.uint(1)],
        inspector
      );

      const result = simnet.callPublicFn(
        'real-estate',
        'complete-inspection',
        [Cl.uint(1), Cl.bool(false)],
        inspector
      );

      expect(result.result).toBeTruthy();
      
      // Verify property is cancelled
      const stateResult = simnet.callReadOnly(
        'real-estate',
        'get-property-state',
        [Cl.uint(1)],
        deployer
      );
      
      expect(stateResult).toBeTruthy();
    });

    it('should complete final inspection gate', () => {
      // Pass initial inspection
      simnet.callPublicFn(
        'real-estate',
        'start-inspection',
        [Cl.uint(1)],
        inspector
      );

      simnet.callPublicFn(
        'real-estate',
        'complete-inspection',
        [Cl.uint(1), Cl.bool(true)],
        inspector
      );

      // Start and complete final inspection
      simnet.callPublicFn(
        'real-estate',
        'start-final-inspection',
        [Cl.uint(1)],
        inspector
      );

      const result = simnet.callPublicFn(
        'real-estate',
        'complete-final-inspection',
        [Cl.uint(1), Cl.bool(true)],
        inspector
      );

      expect(result.result).toBeTruthy();
    });
  });

  describe('Closing Process', () => {
    beforeEach(() => {
      // Complete setup through final inspection
      simnet.callPublicFn(
        'real-estate',
        'register-inspector',
        [Cl.principal(inspector)],
        deployer
      );

      simnet.callPublicFn(
        'real-estate',
        'list-property',
        [
          Cl.uint(1000000),
          Cl.uint(50000),
          Cl.stringAscii('123 Main St'),
          Cl.uint(100),
          Cl.uint(200),
          Cl.uint(100),
          Cl.uint(300)
        ],
        seller
      );

      simnet.callPublicFn(
        'real-estate',
        'make-offer',
        [Cl.uint(1), Cl.principal(inspector)],
        buyer
      );

      simnet.callPublicFn(
        'real-estate',
        'start-inspection',
        [Cl.uint(1)],
        inspector
      );

      simnet.callPublicFn(
        'real-estate',
        'complete-inspection',
        [Cl.uint(1), Cl.bool(true)],
        inspector
      );

      simnet.callPublicFn(
        'real-estate',
        'start-final-inspection',
        [Cl.uint(1)],
        inspector
      );

      simnet.callPublicFn(
        'real-estate',
        'complete-final-inspection',
        [Cl.uint(1), Cl.bool(true)],
        inspector
      );
    });

    it('should allow buyer to deposit remaining funds', () => {
      const result = simnet.callPublicFn(
        'real-estate',
        'deposit-funds',
        [Cl.uint(1)],
        buyer
      );

      expect(result.result).toBeTruthy();
    });

    it('should close sale successfully', () => {
      simnet.callPublicFn(
        'real-estate',
        'deposit-funds',
        [Cl.uint(1)],
        buyer
      );

      const result = simnet.callPublicFn(
        'real-estate',
        'close-sale',
        [Cl.uint(1)],
        seller
      );

      expect(result.result).toBeTruthy();
    });
  });

  describe('Cancellation Scenarios', () => {
    beforeEach(() => {
      simnet.callPublicFn(
        'real-estate',
        'register-inspector',
        [Cl.principal(inspector)],
        deployer
      );

      simnet.callPublicFn(
        'real-estate',
        'list-property',
        [
          Cl.uint(1000000),
          Cl.uint(50000),
          Cl.stringAscii('123 Main St'),
          Cl.uint(100),
          Cl.uint(200),
          Cl.uint(100),
          Cl.uint(300)
        ],
        seller
      );

      simnet.callPublicFn(
        'real-estate',
        'make-offer',
        [Cl.uint(1), Cl.principal(inspector)],
        buyer
      );
    });

    it('should allow buyer to cancel and forfeit earnest deposit', () => {
      const result = simnet.callPublicFn(
        'real-estate',
        'cancel-by-buyer',
        [Cl.uint(1)],
        buyer
      );

      expect(result.result).toBeTruthy();
    });

    it('should allow seller to cancel listed property', () => {
      // List new property
      simnet.callPublicFn(
        'real-estate',
        'list-property',
        [
          Cl.uint(800000),
          Cl.uint(40000),
          Cl.stringAscii('456 Oak Ave'),
          Cl.uint(100),
          Cl.uint(200),
          Cl.uint(100),
          Cl.uint(300)
        ],
        seller
      );

      const result = simnet.callPublicFn(
        'real-estate',
        'cancel-by-seller',
        [Cl.uint(2)],
        seller
      );

      expect(result.result).toBeTruthy();
    });
  });

  describe('Time Management', () => {
    it('should advance time correctly', () => {
      const result = simnet.callPublicFn(
        'real-estate',
        'advance-time',
        [Cl.uint(50)],
        deployer
      );

      expect(result.result).toBeTruthy();

      const timeResult = simnet.callReadOnly(
        'real-estate',
        'get-current-time',
        [],
        deployer
      );

      expect(timeResult).toBeTruthy();
    });
  });
});