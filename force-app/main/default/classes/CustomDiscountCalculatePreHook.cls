/**
 * @description Pre-hook processor for calculating custom discounts on sales transaction items.
 *              This class implements the RevSignaling.SignalingApexProcessor interface to apply
 *              product-specific discounts (percentage or amount-based) to quote line items during
 *              the transaction lifecycle.
 * @author Himanshu Sharma
 * @date 30-09-2025
 */
global class CustomDiscountCalculatePreHook implements RevSignaling.SignalingApexProcessor {
    
    /**
     * @description Executes the discount calculation logic for sales transaction items.
     *              Retrieves product information, queries related discount records, calculates
     *              applicable discounts, and updates the transaction context with total discount amounts.
     * @param request The transaction request containing the context instance ID
     * @return RevSignaling.TransactionResponse indicating success or failure with appropriate message
     */
    global RevSignaling.TransactionResponse execute(RevSignaling.TransactionRequest request) {
        RevSignaling.TransactionResponse response = new RevSignaling.TransactionResponse();
        try {
            // Extract context ID from the incoming request
            String contextId = request.ctxInstanceId;
            Context.IndustriesContext industriesContext = new Context.IndustriesContext();
            
            // Query sales transaction items from the context
            Map<String, Object> inputQuery = new Map<String, Object>{
                'contextId' => contextId,
                'tags' => new List<String>{ 'SalesTransactionItem' }
            };
                
            Map<String, Object> queryOutput = industriesContext.queryTags(inputQuery);
            Map<String, Object> queryResult = (Map<String, Object>) queryOutput.get('queryResult');
            List<Object> itemData = (List<Object>) queryResult.get('SalesTransactionItem');

            Set<Id> productIds = new Set<Id>();
            List<Map<String, Object>> itemNodeUpdates = new List<Map<String, Object>>();
            
            // Extract Product IDs from quote line items for discount lookup
            for (Object itemObj : itemData) {
                Map<String, Object> lineItem = (Map<String, Object>) itemObj;
                Map<String, Object> tagValue = (Map<String, Object>) lineItem.get('tagValue');
                if (tagValue != null) {
                    Object productObj = tagValue.get('Product'); 
                    Map<String, Object> productData = (Map<String, Object>) productObj;
                    Object productValue = productData.get('tagValue');
                    // Only include products that are not marked as deleted
                    if(String.ValueOf(productData.get('dmlStatus')) != 'DELETED'){
                        productIds.add((Id) productValue);
                    }
                }
            }
            
            // Query discount records associated with the products and organize by product ID
            Map<Id, List<Discount__c>> discountsByProduct = new Map<Id, List<Discount__c>>();
            for (Discount__c d : [
                SELECT Id, Discount_Percentage__c, Discount_Amount__c, Discount_Type__c, Product__c
                FROM Discount__c
                WHERE Product__c IN :productIds
                AND IsDeleted = false
                ORDER BY CreatedDate ASC
            ]) {
                if (!discountsByProduct.containsKey(d.Product__c)) {
                    discountsByProduct.put(d.Product__c, new List<Discount__c>());
                }
                discountsByProduct.get(d.Product__c).add(d);
            }
                        
            // Calculate total discount for each line item based on product discounts
            for (Object itemObj : itemData) {
                Id productId = null;
                Decimal listPrice = null;
                Decimal lineItemQuantity = null;
                Decimal discountAmount = 0;

                Map<String, Object> itemNode = (Map<String, Object>) itemObj;
                List<Object> dataPath = (List<Object>) itemNode.get('dataPath');
                // Remove root element from path for update operation
                dataPath.remove(0);
                Map<String, Object> tagValue = (Map<String, Object>) itemNode.get('tagValue');
                
                // Skip items without tag values
                if (tagValue == null) continue;
                
                // Extract Product ID from tag value
                Object productObj = tagValue.get('Product');
                Map<String, Object> productData = (Map<String, Object>) productObj;
                Object productValue = productData.get('tagValue');
                productId = (Id) productValue;
                
                // Extract Unit Price from tag value
                Object priceObj = tagValue.get('InputUnitPrice');
                Map<String, Object> priceData = (Map<String, Object>) priceObj;
                Object priceValue = priceData.get('tagValue');
                listPrice = (Decimal) priceValue;
                
                // Extract Line Item Quantity from tag value
                Object LineItemQuantityObj = tagValue.get('LineItemQuantity');
                Map<String, Object> LineItemQuantityData = (Map<String, Object>) LineItemQuantityObj;
                Object LineItemQuantityValue = LineItemQuantityData.get('tagValue');
                lineItemQuantity = (Decimal) LineItemQuantityValue;

                // Apply all applicable discounts for the product
                if (productId != null && listPrice != null && discountsByProduct.containsKey(productId)) {
                    for (Discount__c d : discountsByProduct.get(productId)) {
                        // Calculate percentage-based discount
                        if (d.Discount_Type__c == 'Percentage' && d.Discount_Percentage__c != null) {
                            discountAmount += (listPrice * (d.Discount_Percentage__c / 100));
                        } 
                        // Calculate amount-based discount
                        else if (d.Discount_Type__c == 'Amount' && d.Discount_Amount__c != null) {
                            discountAmount = discountAmount + d.Discount_Amount__c;
                        }
                    }
                    
                    // Ensure discount amount is never negative
                    if (discountAmount < 0) discountAmount = 0;
                    
                    // Prepare node update with total discount (discount per unit * quantity)
                    itemNodeUpdates.add(
                        new Map<String, Object>{
                            'nodePath' => new Map<String, Object>{ 'dataPath' => dataPath },
                            'attributes' => new List<Object>{
                                new Map<String, Object>{
                                    'attributeName'  => 'TotalDiscount__c',
                                    'attributeValue' => discountAmount * lineItemQuantity
                                }
                            }
                        }
                    );
                }
            }
            
            // Update context with calculated discount amounts
            if (!itemNodeUpdates.isEmpty()) {
                Map<String, Object> updateInput = new Map<String, Object>{
                    'contextId' => contextId,
                    'nodePathAndAttributes' => itemNodeUpdates
                };
                industriesContext.updateContextAttributes(updateInput);
            }
            
            // Return success response
            response.status = RevSignaling.TransactionStatus.SUCCESS;
            response.message = 'Discount pre-hook executed successfully';
        }
        catch (Exception ex) {
            // Handle any exceptions and return failure response with error details
            response.status = RevSignaling.TransactionStatus.FAILED;
            response.message = 'Error in discount pre-hook: ' + ex.getMessage() + ' | Line: ' + ex.getLineNumber();
        }
        return response;
    }    
}