/*
 * SPDX-FileCopyrightText: 2026 CESSDA ERIC (support@cessda.eu)
 *
 * SPDX-License-Identifier: Apache-2.0
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *    http://www.apache.org/licenses/LICENSE-2.0
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 *
 */

package eu.cessda.fairtests.server;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

import java.net.URI;

import org.junit.jupiter.api.Test;

import eu.cessda.fairtests.FairTests;
import eu.cessda.fairtests.Result;
import eu.cessda.fairtests.TestType;

class FairTestsControllerTest {

    /** The GET endpoint used to fail with a NullPointerException, as the FairTests service was never set. */
    @Test
    void getEndpointRunsTheRequestedTest() {
        FairTests fairTests = mock(FairTests.class);
        URI url = URI.create("https://example.org/record/1");
        when(fairTests.runTest(TestType.PID, url)).thenReturn(Result.PASS);

        Result result = new FairTestsController(fairTests).accessRights(TestType.PID, url);

        assertEquals(Result.PASS, result);
        verify(fairTests).runTest(TestType.PID, url);
    }
}
